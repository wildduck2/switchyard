---
id: release-and-deploy
title: "Release and deploy"
summary: "The contribution is in. Now the project has to say which commit it shipped, prove that it said so, and point two environments at exactly the thing it built. This lesson cuts a signed annotated tag the origin verifies against its own keyring, collects the four refusals the tag rule produces, runs a release workflow that builds an image into the loopback registry and records the digest as a note on `refs/notes/releases`, promotes that digest through staging and production, and then rebuilds the same source to show why a release is a digest and not a name."
minutes: 120
objectives:
  - "Cut a release with `git tag -s`, and read the tag object the signature lives in"
  - "Verify a tag against a keyring that is not yours, by object id, the way a hook must"
  - "Make an origin accept a release only from a key it holds and a commit it has evidence for"
  - "Find out why a merge needs a pipeline run of its own, even when the work it merged was green"
  - "Run a release workflow with `act` on a tag event, and select a workflow with `-W`"
  - "Record what a release published as a note on `refs/notes/releases`, and push it"
  - "Promote an environment by digest, and say what a rebuild of the same source proves"
  - "Enforce a release tag that is written once, and read both refusals it produces"
sources:
  - title: "git-tag"
    url: https://git-scm.com/docs/git-tag
  - title: "git-verify-tag"
    url: https://git-scm.com/docs/git-verify-tag
  - title: "git-notes"
    url: https://git-scm.com/docs/git-notes
  - title: "githooks: pre-receive"
    url: https://git-scm.com/docs/githooks#pre-receive
resources:
  - title: "Pro Git: signing your work"
    url: https://git-scm.com/book/en/v2/Git-Tools-Signing-Your-Work
    kind: book
    note: "Tags, commits and merges with signatures, and what each of them is worth to somebody who has your key. The chapter behind this lesson's tag rule."
  - title: "OCI image specification: descriptors"
    url: https://github.com/opencontainers/image-spec/blob/main/descriptor.md
    kind: reference
    note: "Why a digest identifies an image and a tag does not. Read the digest field once and the promotion rule in this lesson stops being a style choice."
  - title: "SLSA: provenance"
    url: https://slsa.dev/spec/v1.0/provenance
    kind: docs
    note: "The industry's name for what the release note in this lesson holds: which source produced which artefact, written down by the thing that built it."
---

Everything so far has been about getting one change in. The origin took the contribution, the pipeline said it was green, somebody read it, and `main` moved. Nobody has shipped anything.

Shipping asks a different question. Not *is this change good*, but *which exact thing did we put in front of people, and can we prove it months from now*. That question has three answers in this lesson and they have to agree: a signed tag says which commit, a release note says which image, and the registry says which bytes. A project that can only answer two of the three has a release process in name only.

So the origin gets two more rules, both about tags, and the pipeline gets a second workflow that runs on a tag instead of a branch. The signing you met in [[signing-and-releases]] now has a reader that is not a person: a `pre-receive` hook, the same hook from [[hooks-and-policy]], which verifies against keys the origin itself holds and refuses a release signed by anything else.

## What the lab starts with

`~/lab/capstone/releasing` is the project at the end of the previous lesson. `main` holds the merge, the contribution carries its pipeline note and its review, and the registry this project deploys to — a container of the course's own on `127.0.0.1:5001` — is empty.

```console runnable
$ git log --oneline --graph -3
*   187ae73 merge: a health endpoint the deployment can probe
|\  
| * a5e13ef feat: a health endpoint the deployment can probe
|/  
* 244e00a feat: the app, its Dockerfile and the rules for contributing to it

$ cat VERSION; git status --short --branch
0.1.0
## main...origin/main

$ sh tools/reviews.sh main^2
a5e13ef39519
  pipeline  build=success lint=success scan=success test=success
  review    approved by day@yard.example

$ crane ls 127.0.0.1:5001/yard/app
```

The graph shows the merge commit `187ae73` with two parents: the first is the previous tip of `main`, the second is the contribution. `VERSION` says `0.1.0`, which is the version this project is about to release. The branch line of `git status` says `main...origin/main` with nothing after it, so the clone and the origin agree.

`tools/reviews.sh main^2` reads the two notes the previous lesson attached. `main^2` is the second parent of the merge — the contribution's own commit — and the notes are on that commit, not on the merge. Hold on to that; it is the reason for a refusal later.

`crane ls` prints nothing. The repository `yard/app` has no tags in the registry, so there is nothing deployed and nothing to promote. Every digest you see from here on was produced during this lesson.

## Two more rules

The project writes down what it enforces, so the rules go in `docs/CONTRIBUTING.md` with the other six.

```console runnable
$ sed -n "/^7\./,/authorized/p" docs/CONTRIBUTING.md
7. A release is a signed annotated tag named `v<version>`, and the origin asks five things of one
   before it keeps it: the signature verifies against a key the origin itself holds, the key is on
   the origin's list of keys this project releases with, the commit is on `main`, that commit
   carries a green pipeline run, and `VERSION` on the tree it names is the version in the tag.
8. A release tag is written once. The origin refuses to move one and refuses to delete one, because
   a release names something that was built and deployed, and a name that moves is not evidence.

The three kinds of note are refs, so they are pushed by name: `git push origin refs/notes/pipeline`.
This origin accepts those three refs and release tags, and nothing else outside the contribution
namespace, and it never lets a note move backwards. The keys it verifies tags against live in
`origin.git/release-keys`, and the fingerprints it will accept a release from are one per line in
`origin.git/release-keys/authorized`.
```

Rule 7 is five tests, and it is worth saying why each one is there rather than treating the list as ceremony.

The signature has to verify *against a key the origin holds*. Not against the pusher's keyring — the pusher is the one being checked. Rule 7 says the origin keeps its own copy of the public keys in `origin.git/release-keys`.

The key has to be on the authorized list. A keyring is not a policy: it says *this signature is by this key*, not *this key may release*. The list of fingerprints in `origin.git/release-keys/authorized` is the policy, and it is one line per key.

The commit has to be on `main`, because a release cut from work nobody integrated is a release of something that was never reviewed.

The commit has to carry green pipeline evidence — the note from the previous lesson, for that exact commit.

And `VERSION` on the tree the tag names has to be the version in the tag's name, so that the thing inside the release agrees with what the release is called.

Rule 8 is one sentence with a large consequence: the origin will not move a release tag and will not delete one. A name that can be made to point somewhere else cannot be evidence of anything, and the whole point of a release is to be evidence.

## The keys, and whose they are

The lab has a GnuPG home of its own inside the lab directory, so the keys here touch nothing else on the machine and go away with the folder.

```console runnable
$ export GNUPGHOME=~/lab/capstone/releasing/keyring; gpg --list-secret-keys --keyid-format=short | grep -E "^(sec|uid)"
sec   ed25519/876FEBDF 2026-10-21 [SC]
uid         [ultimate] Day Baker <day@yard.example>
sec   ed25519/CF54258D 2026-10-21 [SC]
uid         [ultimate] Yard Robot <robot@yard.example>

$ git config get user.signingkey
E744FFA058023DE321E9E906CB04DA23876FEBDF

$ cat ../origin.git/release-keys/authorized
E744FFA058023DE321E9E906CB04DA23876FEBDF

$ GNUPGHOME=../origin.git/release-keys gpg --list-keys --keyid-format=short | grep -E "^(pub|uid)"
pub   ed25519/876FEBDF 2026-10-21 [SC]
uid         [ unknown] Day Baker <day@yard.example>
pub   ed25519/CF54258D 2026-10-21 [SC]
uid         [ unknown] Yard Robot <robot@yard.example>
```

Two secret keys, both made for this lab: `Day Baker <day@yard.example>`, the maintainer, and `Yard Robot <robot@yard.example>`, a key that exists so the next section has something real to refuse. `git config get user.signingkey` says day's full fingerprint, `E744FFA058023DE321E9E906CB04DA23876FEBDF`, so `git tag -s` in this clone signs with that key without being told which one.

The last two commands are the origin's side. `origin.git/release-keys/authorized` holds one fingerprint, day's. The origin's own keyring holds *both* public keys, and both show `[ unknown]` trust, because the origin never signed anybody's key and does not need to: trust in the web-of-trust sense is not what the origin is asking. It is asking a much smaller question — which key made this signature — and then comparing the answer against a list it wrote down itself. That separation is the whole design. Importing a key into the keyring lets the origin *identify* a signature; adding a fingerprint to `authorized` is what lets that key *release*.

The configuration side of signing — `user.signingkey`, `gpg.format`, the program git calls — is in [[configuration-and-credentials]]. Here it is already set, and the interesting half is on the receiving end.

## What the hook asks of a tag

The whole tag rule is one `case` branch in the origin's `pre-receive`, and it is short enough to read in one go.

```console runnable
$ sed -n "/refs\/tags\/v\*)/,/^\t\t;;$/p" ../origin.git/hooks/pre-receive
	refs/tags/v*)
		tag=${ref#refs/tags/}
		if [ "$new" = "$zero" ]; then
			reject "$tag is a release; a release tag is written once and this origin does not delete one"
		fi
		if [ "$old" != "$zero" ]; then
			reject "$tag already names $(git rev-parse --short=12 "$old^{commit}") here; a release tag is written once"
		fi
		if [ "$(git cat-file -t "$new")" != tag ]; then
			reject "$tag is not an annotated tag; a release carries a tagger, a message and a signature"
		fi
		who=$(git cat-file -p "$new" | sed -n 's/^tagger .*<\(.*\)> .*/\1/p')
		# the keyring is this origin's own, named here rather than inherited: a push over a local
		# transport hands the hook the pusher's environment, GNUPGHOME and all
		raw=$(GNUPGHOME=$PWD/release-keys git verify-tag --raw "$new" 2>&1 || true)
		fpr=$(printf '%s\n' "$raw" | sed -n 's/^\[GNUPG:\] VALIDSIG \([0-9A-F]*\) .*/\1/p')
		if [ -z "$fpr" ]; then
			reject "$tag carries no signature this origin can verify, and a release is signed"
		fi
		if ! grep -qx "$fpr" release-keys/authorized; then
			reject "$tag is signed by $fpr, which is not a key this project releases with"
		fi
		c=$(git rev-parse "$new^{commit}")
		short=$(git rev-parse --short=12 "$c")
		if ! git merge-base --is-ancestor "$c" refs/heads/main; then
			reject "$tag names $short, which is not on main; a release is cut from integrated work"
		fi
		if ! git notes --ref=pipeline list "$c" > /dev/null 2>&1; then
			reject "no pipeline evidence has arrived for $short, and $tag names it"
		fi
		ev=$(git notes --ref=pipeline show "$c" | python3 -I hooks/check-evidence.py "$c" 2>&1) || reject "$ev"
		v=$(git cat-file -p "$c:VERSION" 2> /dev/null || echo none)
		if [ "v$v" != "$tag" ]; then
			reject "$tag names version ${tag#v} and VERSION on $short says $v"
		fi
		note "$ref $(git rev-parse --short=12 "$new") released $short signed by $who"
		printf 'policy: %s accepted, signed by %s\n' "$tag" "$who" >&2
		;;
```

Read it in the order it runs.

`$new = $zero` is a delete: a push with an all-zero new value asks the origin to remove the ref, and rule 8 refuses it before anything else happens.

`$old != $zero` means the ref already exists here, so this push would move it. Refused, with the commit the tag already names in the message, because that is the thing somebody is about to lose.

`git cat-file -t "$new"` has to say `tag`. A lightweight tag is a ref that points straight at a commit, so the object id in the push is a commit and there is nothing to sign.

The tagger line comes out of the object with `git cat-file -p`, because the hook cannot use `for-each-ref`: the ref does not exist yet. Nothing is created until the hook says yes, so `%(taggeremail)` for that ref would be empty. Everything the hook knows about this tag, it reads from the object by id.

The verification is the line to look at twice:

`raw=$(GNUPGHOME=$PWD/release-keys git verify-tag --raw "$new" 2>&1 || true)`

Three things are deliberate. `GNUPGHOME` is set on the command, naming the origin's own keyring, because a push over a local transport runs the hook as the pusher with the pusher's environment — including whatever `GNUPGHOME` they had exported. A hook that inherited it would be verifying against the keyring of the person it is checking. `--raw` asks gpg for its machine-readable status lines instead of the human text, so the fingerprint can be cut out of `VALIDSIG` rather than scraped from a sentence. And the `|| true` keeps a failed verification from killing the hook, because a bad signature is a case to handle, not an accident.

If no `VALIDSIG` line came back there is no verified signature, and the tag is refused. If there is one, `grep -qx` looks for that exact fingerprint as a whole line in `authorized`.

Then the three questions about the commit. `git merge-base --is-ancestor "$c" refs/heads/main` is the integration test, and it is an ancestor test rather than an equality test so that a release can be cut from a commit `main` has already moved past. `git notes --ref=pipeline list "$c"` asks whether any evidence arrived for that commit at all, and `check-evidence.py` — the reader from the previous lesson — asks whether it is green. Last, `git cat-file -p "$c:VERSION"` reads `VERSION` out of the tree the tag names, which is not the same thing as reading the file in the working directory of whoever is pushing.

The hook refuses five different ways in this lesson — the kind of object, the signature, the key, the integration test and the evidence — and only the version test goes undemonstrated, which is the one you meet when a version bump lands in a commit the release does not name. The objects a tag is made of are in [[refs-and-storage]], and the `cat-file` plumbing used here is from [[git-internals]].

## A tag that is not a tag

The first attempt is the tag command most people type.

```console runnable
$ git tag v0.1.0; git cat-file -t v0.1.0
commit

$ git push origin v0.1.0
remote: policy: v0.1.0 is not an annotated tag; a release carries a tagger, a message and a signature        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 -> v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ git tag -d v0.1.0
Deleted tag 'v0.1.0' (was 187ae73)
```

`git tag v0.1.0` makes a lightweight tag: `git cat-file -t v0.1.0` says `commit`, because the ref points directly at the merge. There is no tag object, so there is no tagger, no message and nowhere for a signature to live.

The push is refused and the refusal arrives as `remote: policy:` lines above git's own report. Git prints `! [remote rejected]` with the hook's name, and `git tag -d` cleans up locally. Note what the refusal did *not* do: nothing at the origin changed, so the next attempt starts from the same place.

## An annotated tag with no signature

```console runnable
$ git tag -a v0.1.0 -m "release v0.1.0: the health endpoint"; git cat-file -t v0.1.0
tag

$ git push origin v0.1.0
remote: policy: v0.1.0 carries no signature this origin can verify, and a release is signed        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 -> v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ git tag -d v0.1.0
Deleted tag 'v0.1.0' (was b4011d9)
```

`-a` makes a real tag object — `git cat-file -t` now says `tag` — with a tagger, a date and a message. It is still refused, this time by the signature test: `v0.1.0 carries no signature this origin can verify, and a release is signed`. The message is worded that way on purpose. The hook cannot tell the difference between a tag with no signature and a tag signed by a key it has never seen. Both produce no `VALIDSIG` line, and the honest thing to say is that it has nothing it can verify.

## A signature from the wrong key

```console runnable
$ git tag -s -u robot@yard.example v0.1.0 -m "release v0.1.0: the health endpoint"

$ git tag -v v0.1.0 2>&1 | grep -E "using|Good signature"
gpg:                using EDDSA key 74F83C149A38A0888062CC61E677A2ACCF54258D
gpg: Good signature from "Yard Robot <robot@yard.example>" [ultimate]

$ git push origin v0.1.0
remote: policy: v0.1.0 is signed by 74F83C149A38A0888062CC61E677A2ACCF54258D, which is not a key this project releases with        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 -> v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ git tag -d v0.1.0
Deleted tag 'v0.1.0' (was fb5e4d2)
```

This one is signed, and signed correctly: `git tag -v` in the clone says `Good signature from "Yard Robot <robot@yard.example>"`, because the robot's key is in the clone's keyring and the signature is genuine.

The origin refuses it anyway, and names the fingerprint: `v0.1.0 is signed by 74F83C149A38A0888062CC61E677A2ACCF54258D, which is not a key this project releases with`. The origin can identify the key — it imported both public keys — and that is exactly what makes the refusal useful. A verified signature by an unauthorized key is a different situation from an unverifiable one, and the log will show which it was.

This is the case worth remembering from the whole lesson. "The signature is valid" and "this key may release" are two questions. Systems that answer only the first one ship whatever anybody with a key can push.

## A release cut from work that is not integrated

```console runnable
$ printf "0.2.0\n" > VERSION; git commit -q -a -m "release: the next version"; git log --oneline -1
618d58e release: the next version

$ git tag -s v0.2.0 -m "release v0.2.0: the next version"; git push origin v0.2.0
remote: policy: v0.2.0 names 618d58ede2f5, which is not on main; a release is cut from integrated work        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.2.0 -> v0.2.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ git tag -d v0.2.0; git reset -q --hard origin/main; cat VERSION
Deleted tag 'v0.2.0' (was 46ab71a)
0.1.0
```

Here the version is bumped to `0.2.0` on a commit that is only in this clone, and the tag is signed by the authorized key. The signature tests pass. The refusal comes from the integration test: `v0.2.0 names 618d58ede2f5, which is not on main; a release is cut from integrated work`.

`git reset --hard origin/main` throws the local commit away, and `cat VERSION` shows `0.1.0` again — the bump went with the commit, because `VERSION` is a tracked file and `reset --hard` restores the tree the origin's `main` has.

## The tag the project means

```console runnable
$ git tag -s v0.1.0 -m "release v0.1.0: a health endpoint the deployment can probe"

$ git cat-file -p v0.1.0
object 187ae733bb3b8532e9074330d2dad56dbb0d7369
type commit
tag v0.1.0
tagger Day Baker <day@yard.example> 1792607666 +0000

release v0.1.0: a health endpoint the deployment can probe
-----BEGIN PGP SIGNATURE-----

iHUEABYKAB0WIQTnRP+gWAI94yHp6QbLBNojh2/r3wUCatkFsgAKCRDLBNojh2/r
36ufAP0X6D3EGuc5AeWPUZKJdkHuGUpzVHGEmQgpU0nDe/UO6QEA2IpIgjl/jzND
3IIE2IuZBIISctXvg1jlHRSP0LzSLwg=
=WbaC
-----END PGP SIGNATURE-----

$ git tag -v v0.1.0 2>&1 | head -4
gpg: Signature made Wed Oct 21 18:34:26 2026 UTC
gpg:                using EDDSA key E744FFA058023DE321E9E906CB04DA23876FEBDF
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]
object 187ae733bb3b8532e9074330d2dad56dbb0d7369
```

`git tag -s` signs with `user.signingkey`, so no `-u` is needed. `git cat-file -p v0.1.0` prints the whole tag object, and it is worth naming every line:

`object` is the commit the tag points at. `type commit` says what kind of object that is — tags can point at any object, including other tags. `tag v0.1.0` is the name recorded *inside* the object, which is why renaming the ref does not rename the tag. `tagger` is the identity and the moment. Then a blank line, the message, and the signature, which is an ASCII-armoured block covering everything above it.

That last point is what makes a signed tag useful: the signature covers the tag object's text, and the tag object's text names the commit by id. You cannot keep the signature and change which commit is released.

`git tag -v` asks gpg about it. `Good signature from "Day Baker <day@yard.example>"` with `[ultimate]` trust, because this is the keyring that made the key. The fourth line is the start of the tag object itself: `tag -v` verifies and then prints what it verified.

## Refused for the one reason left

```console runnable
$ git push origin v0.1.0
remote: policy: no pipeline evidence has arrived for 187ae733bb3b, and v0.1.0 names it        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 -> v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ sh tools/evidence.sh HEAD
evidence: 187ae733bb3b carries no pipeline evidence; nobody has published a run for it

$ sh tools/reviews.sh HEAD
187ae733bb3b
  pipeline  nothing published
  review    nobody has read it
```

The tag is annotated, signed, by the authorized key, and the commit is `main`. It is still refused: `no pipeline evidence has arrived for 187ae733bb3b, and v0.1.0 names it`.

`tools/evidence.sh HEAD` says why in the clone's own words: nobody has published a run for the merge commit. And `tools/reviews.sh HEAD` shows both notes missing for it — `pipeline  nothing published`, `review    nobody has read it`.

This is not a bug in the fixture. The previous lesson published evidence for `a5e13ef`, the contribution's commit, and the origin checked that evidence before letting `main` move onto a merge of it. The merge commit is a *different commit*, with a different tree: it is the first time the contribution's code and `main`'s code exist together. Nothing has ever tested that combination. The reviews from the previous lesson are on the contribution for the same reason.

Any project with a release gate meets this on its first day. The usual answer is the one taken here: the pipeline runs on `main` after a merge lands, and the release is cut from a commit whose run has arrived.

## The run main never had

```console runnable
$ sh tools/event.sh
event: events/push-187ae733bb3b.json says 187ae733bb3b on main

$ act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "pipeline:|status:|Job succeeded|Job failed"
[ci/lint]   | pipeline: testing 187ae733bb3b on main
[ci/lint]   | status: lint on 187ae733bb3b is success
[ci/lint] 🏁  Job succeeded
[ci/test]   | pipeline: testing 187ae733bb3b on main
[ci/test]   | status: test on 187ae733bb3b is success
[ci/test] 🏁  Job succeeded
[ci/build]   | pipeline: testing 187ae733bb3b on main
[ci/build]   | status: build on 187ae733bb3b is success
[ci/build] 🏁  Job succeeded
[ci/scan ]   | pipeline: testing 187ae733bb3b on main
[ci/scan ]   | status: scan on 187ae733bb3b is success
[ci/scan ] 🏁  Job succeeded

$ sh tools/publish.sh HEAD
publish: 187ae733bb3b now carries 4 conclusions as a note on refs/notes/pipeline

$ git push origin refs/notes/pipeline
remote: policy: refs/notes/pipeline accepted        
remote: origin: notes/pipeline is now a817b555da4f        
To /home/learner/lab/capstone/releasing/origin.git
   dc02659..a817b55  refs/notes/pipeline -> refs/notes/pipeline

$ sh tools/evidence.sh HEAD
evidence: 187ae733bb3b is green on lint, test, build and scan [build: app:187ae733bb3b is sha256:36384b7c5e66030ff803e95392e5adfd05876cd4f200c9045d8ff7bea03de60a]
```

Nothing here is new; it is the previous two lessons used on a different commit. `tools/event.sh` writes an event file naming `187ae733bb3b` on `main`. `act` runs the pipeline against it, with `-W .github/workflows/ci.yml` selecting the workflow — a detail that matters now that the project has two, and one that [[github-actions]] explains: `act` does not apply a workflow's `on` filters, so without `-W` it would run the release workflow against a branch push as well.

The four jobs pass, each printing the commit it is testing and the conclusion it recorded. `tools/publish.sh HEAD` turns the four records into a note and attaches it to the merge. Pushing `refs/notes/pipeline` is accepted — the origin takes that ref by name — and the fast-forward line shows the notes ref moving from one commit to the next, because a notes ref is a branch of its own with a history.

`tools/evidence.sh HEAD` is now green for the merge, and it quotes the build's own record: `build: app:187ae733bb3b is sha256:36384b7c...`. That digest is the image the *pipeline* built, in the node's local image store. It is not what gets released. The release builds again, deliberately, and the difference is the subject of a later section.

## Accepted

```console runnable
$ git push origin v0.1.0
remote: policy: v0.1.0 accepted, signed by day@yard.example        
remote: origin: v0.1.0 is released, at 187ae733bb3b        
To /home/learner/lab/capstone/releasing/origin.git
 * [new tag]         v0.1.0 -> v0.1.0

$ tail -n 3 ../origin.git/policy.log
2026-10-21T18:34:26Z reject refs/tags/v0.1.0 no pipeline evidence has arrived for 187ae733bb3b, and v0.1.0 names it
2026-10-21T18:34:27Z accept refs/notes/pipeline a817b555da4f recorded
2026-10-21T18:34:27Z accept refs/tags/v0.1.0 6436e7938593 released 187ae733bb3b signed by day@yard.example

$ git -C ../origin.git for-each-ref refs/tags --format="%(refname) %(objecttype) %(*objectname:short=12) %(taggeremail)"
refs/tags/v0.1.0 tag 187ae733bb3b <day@yard.example>
```

Two `remote:` lines, both from the hook: `policy: v0.1.0 accepted, signed by day@yard.example` from the pre-receive side, and `origin: v0.1.0 is released, at 187ae733bb3b` from post-receive. Then git's own `* [new tag]`.

The policy log keeps all of it: the refusal from a minute ago, the notes push that fixed it, and the acceptance, which records the tag object's id `6436e7938593`, the commit `187ae733bb3b`, and who signed it.

The last command reads the origin's tags. `%(objecttype)` is `tag`, so the origin holds a tag object rather than a ref to a commit. `%(*objectname:short=12)` is the *peeled* object — the asterisk means "follow the tag to what it eventually points at" — which is the merge commit. And `%(taggeremail)` comes out of the object the origin now stores, so the origin can answer "who released this" without asking anybody.

## What the release run asks

```console runnable
$ cat tools/releasable.sh
#!/bin/sh
# releasable.sh — the three things this project asks of a tag before it ships what the tag names
set -eu
tag=${1:?releasable.sh needs a tag}
sha=$(git rev-parse "$tag^{commit}")
short=$(printf '%.12s' "$sha")
if ! git merge-base --is-ancestor "$sha" main; then
	printf 'releasable: %s names %s, which is not on main; a release is cut from integrated work\n' "$tag" "$short" >&2
	exit 1
fi
if ! sh tools/evidence.sh "$sha" > /dev/null 2>&1; then
	printf 'releasable: %s names %s, which carries no green pipeline evidence\n' "$tag" "$short" >&2
	exit 1
fi
v=$(git cat-file -p "$sha:VERSION")
if [ "v$v" != "$tag" ]; then
	printf 'releasable: %s names version %s and VERSION on %s says %s\n' "$tag" "${tag#v}" "$short" "$v" >&2
	exit 1
fi
printf 'releasable: %s is %s, on main, green, and the tree it names says %s\n' "$tag" "$short" "$v"
```

`tools/releasable.sh` is the same three questions about the commit that the hook asks, in the pipeline's voice: on `main`, green, and `VERSION` matching. It does not re-check the signature, because by the time this runs the origin has already refused anything unsigned — the gate lives in one place and the run states what it is relying on.

Its last line, when everything holds, names all three facts at once: `v0.1.0 is 187ae733bb3b, on main, green, and the tree it names says 0.1.0`.

## The release workflow

```console runnable
$ cat .github/workflows/release.yml
name: release
# GitHub runs this for pushed release tags and nothing else. act does not apply the filter, so a
# run here names the workflow it means with -W, and the first step refuses anything but a tag.
on:
  push:
    tags:
      - 'v*'
jobs:
  check:
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          case "$ref" in
          refs/tags/*) ;;
          *) echo "release: this workflow releases tags, and this event is about $ref"; exit 1 ;;
          esac
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: releasable
        run: |
          cd "$REPO"
          sh tools/releasable.sh "$TAG"
  publish:
    needs: check
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: publish
        run: |
          cd "$REPO"
          sh tools/publish-image.sh "$TAG"
  record:
    needs: publish
    runs-on: self-hosted
    steps:
      - name: the tag this run is about
        run: |
          cd "$REPO"
          ref=$(sh tools/event-ref.sh "$GITHUB_EVENT_PATH")
          echo "TAG=${ref#refs/tags/}" >> "$GITHUB_ENV"
      - name: record
        run: |
          cd "$REPO"
          sh tools/release-note.sh "$TAG"
      - name: stage
        run: |
          cd "$REPO"
          sh tools/promote.sh staging "$TAG"
```

`on: push: tags: ['v*']` is what GitHub would use to decide when this runs. `act` ignores it, which is why the comment is there and why the first step of every job reads the ref out of the event file itself and refuses anything that is not a tag. A workflow that trusts its trigger on one runner and checks on another is a workflow with two behaviours.

Three jobs, chained with `needs`: `check` asks whether the tag may be released, `publish` builds and pushes the image, `record` writes down what was published and points staging at it. Nothing downstream runs if `check` fails, which is the whole reason `check` is a job and not a step.

Every job repeats the same first step — read the ref from `$GITHUB_EVENT_PATH`, put `TAG` into `$GITHUB_ENV`. It has to, because jobs do not share environment: `$GITHUB_ENV` carries values from step to step *within* a job and nowhere else. The repetition is honest about what a job is.

And every `run` starts with `cd "$REPO"`, because `act` runs a self-hosted job in a copy of the repository under its own cache directory, not in the checkout you are standing in. `--env REPO=$PWD` is what makes the real working tree reachable, and [[github-actions]] has the detail.

## The event a tag push makes

```console runnable
$ sh tools/release-event.sh v0.1.0
release-event: events/tag-v0.1.0.json says v0.1.0 is the tag 6436e7938593 on 187ae733bb3b

$ cat events/tag.json
{
  "ref": "refs/tags/v0.1.0",
  "before": "0000000000000000000000000000000000000000",
  "after": "6436e7938593957cf3d7992876e7861be0529ed5",
  "head_commit": { "id": "187ae733bb3b8532e9074330d2dad56dbb0d7369", "message": "merge: a health endpoint the deployment can probe" },
  "pusher": { "email": "day@yard.example" },
  "repository": { "name": "app", "full_name": "yard/app", "default_branch": "main" }
}
```

`tools/release-event.sh v0.1.0` writes the event file a tag push would produce and prints what it says: `v0.1.0 is the tag 6436e7938593 on 187ae733bb3b`. Both ids matter, and they are different kinds of thing: the tag object, and the commit it points at.

In the file, `ref` is `refs/tags/v0.1.0` — the thing the workflow filters on and the first step reads — and `before` is all zeros, because the tag did not exist before this push. `after` is the tag *object*, which is what the ref now points at. `head_commit.id` is the commit. A release run that confused those two would build the right source and record the wrong id.

## The run

```console runnable
$ act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO=$PWD 2>&1 | grep -E "Run |releasable:|publish-image:|release-note:|promote:|Job succeeded|Job failed"
[release/check] ⭐ Run Set up job
[release/check] ⭐ Run Main the tag this run is about
[release/check] ⭐ Run Main releasable
[release/check]   | releasable: v0.1.0 is 187ae733bb3b, on main, green, and the tree it names says 0.1.0
[release/check] ⭐ Run Complete job
[release/check] 🏁  Job succeeded
[release/publish] ⭐ Run Set up job
[release/publish] ⭐ Run Main the tag this run is about
[release/publish] ⭐ Run Main publish
[release/publish]   | publish-image: v0.1.0 is 127.0.0.1:5001/yard/app:0.1.0 at sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794
[release/publish] ⭐ Run Complete job
[release/publish] 🏁  Job succeeded
[release/record ] ⭐ Run Set up job
[release/record ] ⭐ Run Main the tag this run is about
[release/record ] ⭐ Run Main record
[release/record ]   | release-note: 187ae733bb3b now carries v0.1.0 as a note on refs/notes/releases
[release/record ] ⭐ Run Main stage
[release/record ]   | promote: staging now serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0
[release/record ] ⭐ Run Complete job
[release/record ] 🏁  Job succeeded
```

The `Run` lines are act's own step markers, kept here so the shape of a run is visible: each job sets up, runs its steps in order, and completes.

`check` prints the releasable line. `publish` builds the image with the version and the short commit as build arguments, pushes it to `127.0.0.1:5001/yard/app:0.1.0`, and reports the digest the registry gave back: `sha256:fef0d7e8...`. `record` attaches the manifest to the commit as a note on `refs/notes/releases`, then promotes staging to the digest it just published.

Staging is promoted by the release run itself, and production is not. That is a deliberate split: the thing that builds may put the artefact where it can be tested, and moving it in front of people is a separate act by a person. Hosted release pipelines draw the same line with environment protection rules, which is the hosted shape of [[delivery]].

## The manifest

```console runnable
$ cat releases/v0.1.0.json
{
  "tag": "v0.1.0",
  "version": "0.1.0",
  "commit": "187ae733bb3b8532e9074330d2dad56dbb0d7369",
  "image": "127.0.0.1:5001/yard/app",
  "digest": "sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794",
  "at": "2026-10-21T18:34:28Z"
}

$ git notes --ref=releases list
ff98ab48b10615932e5afd8f81b629e804b09b00 187ae733bb3b8532e9074330d2dad56dbb0d7369

$ sh tools/released.sh v0.1.0
released: v0.1.0 is 187ae733bb3b, 127.0.0.1:5001/yard/app at sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794
```

`releases/v0.1.0.json` is what the run wrote: the tag, the version, the full commit, the image repository, the digest, and when. It is in `.gitignore` — like `status/` and `logs/` before it, a run's output is not a commit — so on its own it would stay on the machine that made it.

Which is why the next line exists. `git notes --ref=releases list` shows one note: the note blob's id, then the commit it is attached to. The manifest is now a git object, attached to the commit it describes, and it can travel.

`tools/released.sh v0.1.0` reads it back the way anybody else would: resolve the tag to a commit, read the note on that commit, and answer. The tool refuses to answer from `releases/` on disk, on purpose, because the question "what did we ship for this tag" has to be answerable in a clone that never ran the release.

## Two names, one digest

```console runnable
$ crane ls 127.0.0.1:5001/yard/app
0.1.0
staging

$ crane digest 127.0.0.1:5001/yard/app:0.1.0
sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794

$ crane digest 127.0.0.1:5001/yard/app:staging
sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794
```

The registry now has two tags, `0.1.0` and `staging`, and `crane digest` says they are the same bytes: `sha256:fef0d7e8...` for both.

That is what `crane tag` did — it pointed another name at an existing manifest. Nothing was rebuilt, nothing was re-uploaded, and there is no copy. Two names, one digest, and the digest is the thing that was actually built.

## Sending the manifest where everybody can read it

```console runnable
$ git push origin refs/notes/releases
remote: policy: refs/notes/releases accepted        
remote: origin: notes/releases is now a0c8078f657b        
To /home/learner/lab/capstone/releasing/origin.git
 * [new reference]   refs/notes/releases -> refs/notes/releases

$ git -C ../origin.git notes --ref=releases show v0.1.0^{commit}
{
  "tag": "v0.1.0",
  "version": "0.1.0",
  "commit": "187ae733bb3b8532e9074330d2dad56dbb0d7369",
  "image": "127.0.0.1:5001/yard/app",
  "digest": "sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794",
  "at": "2026-10-21T18:34:28Z"
}
```

`refs/notes/releases` is the third notes ref this project uses, and the origin's hook accepts it alongside `refs/notes/pipeline` and `refs/notes/reviews`. The push is a new reference, so git reports `* [new reference]`.

Then the manifest is read out of the *bare* repository, with `git -C ../origin.git`, to prove the point: `git notes --ref=releases show v0.1.0^{commit}`. The origin can now answer which image belongs to which release, from the tag name alone, with nothing but the repository. A year from now, when the machine that ran the release is gone, that question still has an answer.

## Promotion is a digest, not a name

```console runnable
$ cat tools/promote.sh
#!/bin/sh
# promote.sh — point an environment at the digest a release recorded, and at nothing else
set -eu
: "${REGISTRY:=127.0.0.1:5001}"
env=${1:?promote.sh needs an environment}
tag=${2:?promote.sh needs a release tag}
case "$env" in
staging | production) ;;
*)
	printf 'promote: the environments are staging and production, and %s is neither\n' "$env" >&2
	exit 1
	;;
esac
d=$(sh tools/released.sh "$tag" digest)
crane tag "$REGISTRY/yard/app@$d" "$env" > /dev/null 2>&1
now=$(crane digest "$REGISTRY/yard/app:$env")
if [ "$now" != "$d" ]; then
	printf 'promote: %s serves %s and %s is %s\n' "$env" "$now" "$tag" "$d" >&2
	exit 1
fi
printf 'promote: %s now serves %s, which is %s\n' "$env" "$d" "$tag"
```

`tools/promote.sh` is twenty-one lines and every one of them is the lesson.

The environment name is checked against a list, so a typo cannot create a third environment that looks real.

The digest comes from `tools/released.sh "$tag" digest` — the note, not the registry, and not an argument. There is no way to promote a digest that no release claims, because the only digest this tool can reach is one that is written down.

`crane tag "$REGISTRY/yard/app@$d" "$env"` points the environment's name at that digest. The `@` form is the digest form of an image reference, and it is what makes this a promotion rather than a rebuild.

Then it reads the environment's digest back and compares. A deployment tool that does not verify what it did is a deployment tool that reports success for a race it lost.

## Production

```console runnable
$ sh tools/deployed.sh production
deployed: nothing is deployed to production

$ sh tools/promote.sh production v0.1.0
promote: production now serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0

$ sh tools/deployed.sh staging
deployed: staging serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0 from 187ae733bb3b

$ sh tools/deployed.sh production
deployed: production serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0 from 187ae733bb3b

$ sh tools/promote.sh preprod v0.1.0
promote: the environments are staging and production, and preprod is neither
```

Before the promotion, `tools/deployed.sh production` says nothing is deployed there — `crane digest` has no `production` tag to resolve.

After it, both environments answer with the digest and the release: `production serves sha256:fef0d7e8..., which is v0.1.0 from 187ae733bb3b`. Read that as a chain, because that is what it is: the registry answers which digest, the note answers which release claimed that digest, and the tag answers which commit. Three independent records that agree.

The last command tries `preprod`. There is no such environment, and the tool says so instead of creating it.

## The same source, a different image

```console runnable
$ docker build -q --no-cache --build-arg VERSION=0.1.0 --build-arg REVISION=$(git rev-parse --short=12 v0.1.0^{commit}) -t 127.0.0.1:5001/yard/app:0.1.0 .
sha256:ad98115adb31e2feb31181ab16bafdfcf072bb566bb3208fb8b1e078a1a5cc6d

$ docker push -q 127.0.0.1:5001/yard/app:0.1.0
127.0.0.1:5001/yard/app:0.1.0

$ crane digest 127.0.0.1:5001/yard/app:0.1.0
sha256:ad98115adb31e2feb31181ab16bafdfcf072bb566bb3208fb8b1e078a1a5cc6d

$ sh tools/released.sh v0.1.0 digest
sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794
```

Nothing about the source changed. The same commit, the same build arguments, the same `Dockerfile` — with `--no-cache`, which makes the build run its layers again instead of reusing cached ones.

The digest is different: `sha256:ad98115a...` where the release recorded `sha256:fef0d7e8...`. Timestamps inside the layers differ, so the bytes differ, so the digest differs. The id `docker build -q` printed is the same value the registry reports, because this node keeps images in its containerd store, where an image's identity *is* its manifest digest.

And because the rebuild was tagged `0.1.0` and pushed, the registry's `0.1.0` now means something other than what was released. The name moved. Nobody edited a release, nobody pushed a git tag, and the version name in the registry is no longer the thing the project shipped.

This is not a contrived accident. A rebuild from the same commit happens whenever a build is retried, and a mutable tag is enough to make two people looking at `0.1.0` see different software.

## What production is still serving

```console runnable
$ sh tools/deployed.sh production
deployed: production serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0 from 187ae733bb3b

$ docker run --rm 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html
Unable to find image '127.0.0.1:5001/yard/app:production' locally
production: Pulling from yard/app
Digest: sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794
Status: Downloaded newer image for 127.0.0.1:5001/yard/app:production
app 0.1.0 187ae733bb3b

$ cat tools/deployed.sh
#!/bin/sh
# deployed.sh — which release an environment is serving, answered by the registry and the notes
set -eu
: "${REGISTRY:=127.0.0.1:5001}"
env=${1:?deployed.sh needs an environment}
if ! d=$(crane digest "$REGISTRY/yard/app:$env" 2> /dev/null); then
	printf 'deployed: nothing is deployed to %s\n' "$env" >&2
	exit 1
fi
for c in $(git notes --ref=releases list | cut -d' ' -f2); do
	n=$(git notes --ref=releases show "$c")
	if printf '%s' "$n" | grep -q "\"digest\": \"$d\""; then
		t=$(printf '%s' "$n" | python3 -I -c 'import json, sys
print(json.load(sys.stdin)["tag"])')
		printf 'deployed: %s serves %s, which is %s from %.12s\n' "$env" "$d" "$t" "$c"
		exit 0
	fi
done
printf 'deployed: %s serves %s, and no release recorded here claims it\n' "$env" "$d" >&2
exit 1
```

Production did not move. It is still `sha256:fef0d7e8...`, still `v0.1.0`, still from `187ae733bb3b`, because it was promoted to a digest and a digest cannot be repointed.

The proof is the last two commands. Running the image that `production` names pulls it from the registry — the pull prints the digest it resolved, which is the released one — and the page inside it says `app 0.1.0 187ae733bb3b`. The revision baked into the artefact is the commit the signed tag names. Source, record and bytes agree.

`tools/deployed.sh` is how that answer is built. It asks the registry for the environment's digest, then walks the release notes looking for one that claims it, and prints the tag and commit from the note that does. Its last line is the interesting one: an environment serving a digest no release claims is reported as exactly that, rather than silently passing. If the rebuild had been promoted, that is the line this lesson would end on.

## A release tag is written once

```console runnable
$ git commit -q --allow-empty -m "release: a commit after the release"; git tag -f -s v0.1.0 -m "release v0.1.0: moved"
Updated tag 'v0.1.0' (was 6436e79)

$ git push origin v0.1.0
To /home/learner/lab/capstone/releasing/origin.git
 ! [rejected]        v0.1.0 -> v0.1.0 (already exists)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'
hint: Updates were rejected because the tag already exists in the remote.

$ git push --force origin v0.1.0
remote: policy: v0.1.0 already names 187ae733bb3b here; a release tag is written once        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 -> v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'
```

An empty commit, then `git tag -f -s` moves the local tag to it: `Updated tag 'v0.1.0' (was 6436e79)`. The local tag now names a different commit than the origin's.

The plain push does not even reach the origin. Git refuses it client-side — `! [rejected] v0.1.0 -> v0.1.0 (already exists)` with a hint — because git treats a tag as a name that does not move, and will not update one on a remote without being told to.

`--force` tells it to, and that is what reaches the hook. The refusal comes back from the origin: `v0.1.0 already names 187ae733bb3b here; a release tag is written once`. Two layers, two different mechanisms. The client's rule is a convention you can override; the origin's rule is a rule.

## And it is not deleted

```console runnable
$ git push origin :refs/tags/v0.1.0
remote: policy: v0.1.0 is a release; a release tag is written once and this origin does not delete one        
To /home/learner/lab/capstone/releasing/origin.git
 ! [remote rejected] v0.1.0 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/releasing/origin.git'

$ git reset -q --hard origin/main; git tag -d v0.1.0
Deleted tag 'v0.1.0' (was c484f7b)

$ git fetch origin --tags
From /home/learner/lab/capstone/releasing/origin
 * [new tag]         v0.1.0     -> v0.1.0

$ git cat-file -p v0.1.0 | sed -n "1,4p"
object 187ae733bb3b8532e9074330d2dad56dbb0d7369
type commit
tag v0.1.0
tagger Day Baker <day@yard.example> 1792607666 +0000
```

`git push origin :refs/tags/v0.1.0` is the delete form — an empty source for that destination — and the hook catches it on the all-zero new value: `v0.1.0 is a release; a release tag is written once and this origin does not delete one`.

Then the clone is put back. `git reset --hard origin/main` drops the empty commit, `git tag -d` removes the moved local tag, and `git fetch origin --tags` brings the origin's tag back: `* [new tag] v0.1.0`. Reading the object again shows it naming `187ae733bb3b` with day as the tagger — the release, unchanged, recovered from the one place that refused to let it change.

## The whole story in one log

```console runnable
$ cat ../origin.git/policy.log
2026-10-21T18:34:25Z accept refs/heads/contrib/ash/health-endpoint a5e13ef39519 p-ash-health-endpoint
2026-10-21T18:34:26Z accept refs/notes/pipeline dc026599e795 recorded
2026-10-21T18:34:26Z accept refs/notes/reviews 76005408acbb recorded
2026-10-21T18:34:26Z accept refs/heads/main 187ae733bb3b integrated a5e13ef39519 approved by day@yard.example
2026-10-21T18:34:26Z reject refs/tags/v0.1.0 v0.1.0 is not an annotated tag; a release carries a tagger, a message and a signature
2026-10-21T18:34:26Z reject refs/tags/v0.1.0 v0.1.0 carries no signature this origin can verify, and a release is signed
2026-10-21T18:34:26Z reject refs/tags/v0.1.0 v0.1.0 is signed by 74F83C149A38A0888062CC61E677A2ACCF54258D, which is not a key this project releases with
2026-10-21T18:34:26Z reject refs/tags/v0.2.0 v0.2.0 names 618d58ede2f5, which is not on main; a release is cut from integrated work
2026-10-21T18:34:26Z reject refs/tags/v0.1.0 no pipeline evidence has arrived for 187ae733bb3b, and v0.1.0 names it
2026-10-21T18:34:27Z accept refs/notes/pipeline a817b555da4f recorded
2026-10-21T18:34:27Z accept refs/tags/v0.1.0 6436e7938593 released 187ae733bb3b signed by day@yard.example
2026-10-21T18:34:28Z accept refs/notes/releases a0c8078f657b recorded
2026-10-21T18:34:29Z reject refs/tags/v0.1.0 v0.1.0 already names 187ae733bb3b here; a release tag is written once
2026-10-21T18:34:29Z reject refs/tags/v0.1.0 v0.1.0 is a release; a release tag is written once and this origin does not delete one
```

Fourteen lines, and they are a release in order: the contribution accepted, its evidence and review, the merge, four refused tags, the merge's own evidence, the tag accepted, the manifest accepted, and two refusals of attempts to move and delete the release.

Every refusal says which rule and which object. Every acceptance records what it kept. Nobody had to be trusted, and nobody had to remember.

## Where the project stands

```console runnable
$ sh tools/released.sh v0.1.0
released: v0.1.0 is 187ae733bb3b, 127.0.0.1:5001/yard/app at sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794

$ sh tools/deployed.sh production
deployed: production serves sha256:fef0d7e84ca7e14ee03de90c4f2cedd801cdae2c827c46dc8ee1d5a76a79f794, which is v0.1.0 from 187ae733bb3b

$ git log --oneline --graph --decorate -2
*   187ae73 (HEAD -> main, tag: v0.1.0, origin/main, origin/HEAD) merge: a health endpoint the deployment can probe
|\  
| * a5e13ef (origin/contrib/ash/health-endpoint) feat: a health endpoint the deployment can probe
|/  
```

`v0.1.0` is a signed tag on `187ae73`, the origin holds it and will not let it change, the release note says which image was published, production serves that image, and the image says which commit it came from.

That is a provenance chain with no gaps in it, built from a bare repository, a hook, two workflows and a registry on loopback. The hosted versions of all of this — release pages, signed attestations, environment protection — are in [[hosted-project-workflows]] and [[delivery]], and they are the same four records with better buttons.

## What to remember

A release is a claim, and a claim needs a record somebody else can check. This project makes four of them agree: the tag says which commit, the evidence says that commit was tested, the note says which image, and the registry says which bytes.

Verify signatures against keys *you* hold, and keep the list of who may release separately from the keyring. A valid signature answers which key; only your own list answers whether that key may ship.

A merge commit is a commit nobody has tested. Run the pipeline on `main` after integration if you intend to release from it.

Promote digests, not names. A tag in a registry is a mutable pointer, and the same source rebuilt is different bytes.

And write a release tag once. Git itself will not move one without `--force`, which tells you what the convention is; an origin that refuses the forced push is what makes it true.

## Tasks

```task
id: release-cut-the-release
title: Cut the release the origin will keep
goal: |
  `~/lab/capstone/cutting` holds the project at the end of the previous lesson: a policed `origin.git`, the maintainer's clone `day` on a `main` whose tip is the merge, the contribution's own pipeline note and review already at the origin, and a `keyring` directory with the maintainer's signing key in it.

  Release `v0.1.0`. The origin will refuse the tag until the commit it names carries a green pipeline run of its own, so produce that run first, publish it and send it. Then make the signed annotated tag, push it, and save both streams of that push to `tagged.txt` in the lab directory.

  Do not move `main`, and publish no image.
hints:
  - 'The keys are in the lab, not in your account. `export GNUPGHOME=<lab>/keyring` before anything that signs or verifies.'
  - 'The merge is a commit nobody has tested. `tools/event.sh`, then `act` with `-W .github/workflows/ci.yml`, then `tools/publish.sh`.'
  - 'A notes ref is pushed by name, and `tools/evidence.sh HEAD` tells you when the gate would pass.'
  - '`git tag -s` signs with `user.signingkey`, which this clone already has set.'
checks:
  - name: The origin holds a release tag object
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && git for-each-ref refs/tags --format="%(refname) %(objecttype)"'
    expect: "refs/tags/v0.1.0 tag"
  - name: It names the merge on main
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && test "$(git rev-parse refs/tags/v0.1.0^{commit})" = "$(git rev-parse refs/heads/main)" && echo same'
    expect: "same"
  - name: Its signature verifies against a key the project authorizes
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && GNUPGHOME=$PWD/release-keys git verify-tag --raw refs/tags/v0.1.0 2>&1 | grep VALIDSIG | cut -d" " -f3 | grep -cxf release-keys/authorized'
    expect: "1"
  - name: The tagger is the maintainer
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && git for-each-ref refs/tags/v0.1.0 --format="%(taggeremail)"'
    expect: "<day@yard.example>"
  - name: The origin recorded accepting it
    run: 'grep -c "accept refs/tags/v0.1.0" /home/learner/lab/capstone/cutting/origin.git/policy.log'
    expect: "1"
  - name: The merge's own pipeline evidence reached the origin
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && git notes --ref=pipeline list | wc -l'
    expect: "2"
  - name: And it is green for the merge
    run: 'cd /home/learner/lab/capstone/cutting/day && sh tools/evidence.sh main | grep -c "is green on lint, test, build and scan"'
    expect: "1"
  - name: The saved push says the origin kept the release
    run: 'grep -c "policy: v0.1.0 accepted, signed by day@yard.example" /home/learner/lab/capstone/cutting/tagged.txt'
    expect: "1"
  - name: The tree the tag names says the version in its name
    run: 'cd /home/learner/lab/capstone/cutting/day && git cat-file -p v0.1.0^{commit}:VERSION'
    expect: "0.1.0"
  - name: Main is where the origin has it
    run: 'cd /home/learner/lab/capstone/cutting/day && test "$(git tag | wc -l)" = 1 && test "$(git rev-parse HEAD)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
  - name: Nothing was published for the release
    run: 'cd /home/learner/lab/capstone/cutting/day && test "$(git tag | wc -l)" = 1 && git notes --ref=releases list | wc -l'
    expect: "0"
  - name: And the origin took no other tag
    run: 'cd /home/learner/lab/capstone/cutting/origin.git && git for-each-ref refs/tags | wc -l'
    expect: "1"
setup: |
  RELEASE_DIR=/home/learner/lab/capstone/cutting
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/capstone/cutting
  export GNUPGHOME=$D/keyring
  cd $D/day
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/publish.sh HEAD
  git push origin refs/notes/pipeline
  sh tools/evidence.sh HEAD
  git tag -s v0.1.0 -m "release v0.1.0: a health endpoint the deployment can probe"
  git push origin v0.1.0 > $D/tagged.txt 2>&1
  cat $D/tagged.txt
```

```task
id: release-three-refusals
title: Collect three refusals from the tag rule
goal: |
  `~/lab/capstone/declining` holds the same lab, untouched.

  Make the origin refuse a release three times, for three different reasons, and keep what it said each time. Save both streams of each push: the refusal about the kind of object to `plain.txt`, the refusal about the key to `wrongkey.txt`, and the refusal about integration to `offmain.txt`, all in the lab directory.

  The second refusal has to be about a signature the origin can verify and will not accept. The third has to be a `v0.2.0` release of a commit that is not on `main`.

  Leave nothing behind: no tags in the clone, no tags at the origin, and `main` where you found it.
hints:
  - 'Three different reasons means three different tags: the one `git tag` makes on its own, one signed by the key this project does not release with, and one on a commit you have not pushed.'
  - 'The lab has two secret keys. `git tag -s -u <email>` picks the other one.'
  - 'A refused push changes nothing at the origin, so each attempt starts from the same place.'
  - '`git tag -d` and `git reset --hard origin/main` put the clone back.'
checks:
  - name: The first refusal is about the kind of object
    run: 'grep -c "is not an annotated tag" /home/learner/lab/capstone/declining/plain.txt'
    expect: "1"
  - name: The second refusal names a key the project does not release with
    run: 'grep -c "which is not a key this project releases with" /home/learner/lab/capstone/declining/wrongkey.txt'
    expect: "1"
  - name: And the key it names is the one the project did not authorize
    run: 'cd /home/learner/lab/capstone/declining && test "$(sed -n "s/.*is signed by \([0-9A-F]*\),.*/\1/p" wrongkey.txt)" = "$(GNUPGHOME=$PWD/keyring gpg --list-keys --with-colons robot@yard.example | sed -n "s/^fpr:*\([0-9A-F]*\):.*/\1/p" | head -1)" && echo same'
    expect: "same"
  - name: The third refusal is about integration
    run: 'grep -c "which is not on main; a release is cut from integrated work" /home/learner/lab/capstone/declining/offmain.txt'
    expect: "1"
  - name: And it is about the second version
    run: 'grep -c "^remote: policy: v0.2.0 " /home/learner/lab/capstone/declining/offmain.txt'
    expect: "1"
  - name: The origin logged three refusals of tags
    run: 'grep -c "reject refs/tags" /home/learner/lab/capstone/declining/origin.git/policy.log'
    expect: "3"
  - name: And accepted none
    run: 'cd /home/learner/lab/capstone/declining && test "$(grep -c "reject refs/tags" origin.git/policy.log)" = 3 && grep -c "accept refs/tags" origin.git/policy.log'
    expect: "0"
  - name: The origin kept no tag
    run: 'cd /home/learner/lab/capstone/declining && test "$(grep -c "reject refs/tags" origin.git/policy.log)" = 3 && git -C origin.git for-each-ref refs/tags | wc -l'
    expect: "0"
  - name: No tag is left in the clone
    run: 'cd /home/learner/lab/capstone/declining/day && test "$(grep -c "reject refs/tags" ../origin.git/policy.log)" = 3 && git tag | wc -l'
    expect: "0"
  - name: The clone is back on the origin's main
    run: 'cd /home/learner/lab/capstone/declining/day && test "$(grep -c "reject refs/tags" ../origin.git/policy.log)" = 3 && test "$(git rev-parse HEAD)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
  - name: The version in the tree is the one that was there
    run: 'cd /home/learner/lab/capstone/declining/day && test "$(grep -c "reject refs/tags" ../origin.git/policy.log)" = 3 && cat VERSION'
    expect: "0.1.0"
  - name: And the origin's main never moved
    run: 'cd /home/learner/lab/capstone/declining/origin.git && test "$(grep -c "reject refs/tags" policy.log)" = 3 && git rev-list --count refs/heads/main'
    expect: "3"
setup: |
  RELEASE_DIR=/home/learner/lab/capstone/declining
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/capstone/declining
  export GNUPGHOME=$D/keyring
  cd $D/day
  git tag v0.1.0
  git push origin v0.1.0 > $D/plain.txt 2>&1
  git tag -d v0.1.0
  git tag -s -u robot@yard.example v0.1.0 -m "release v0.1.0: the health endpoint"
  git push origin v0.1.0 > $D/wrongkey.txt 2>&1
  git tag -d v0.1.0
  printf "0.2.0\n" > VERSION
  git commit -q -a -m "release: the next version"
  git tag -s v0.2.0 -m "release v0.2.0: the next version"
  git push origin v0.2.0 > $D/offmain.txt 2>&1
  git tag -d v0.2.0
  git reset -q --hard origin/main
  cat $D/plain.txt $D/wrongkey.txt $D/offmain.txt
```

```task
id: release-ship-it
title: Ship the release and put it in front of people
goal: |
  `~/lab/capstone/shipping` holds the same lab, untouched, and the registry on `127.0.0.1:5001` has nothing in `yard/app`.

  Take `v0.1.0` all the way out: give the merge its pipeline run, cut and push the signed tag, write the tag event, run the release workflow with `act`, send the release note to the origin, and promote `production` to the release. Save both streams of `tools/deployed.sh production` to `deployed.txt` in the lab directory once production is serving it.

  Promote nothing by hand with `crane`: the project has a tool for it.
hints:
  - 'The release workflow is a second workflow in the same repository, so the run has to name it with `-W`.'
  - '`tools/release-event.sh <tag>` writes the event, and leaves a copy at `events/tag.json`.'
  - 'The run points staging at the release. Production is a person''s decision, with `tools/promote.sh`.'
  - '`tools/released.sh` answers from the note, so the note has to exist before a promotion can.'
checks:
  - name: The release manifest names the tag
    run: 'cd /home/learner/lab/capstone/shipping/day && grep -c "\"tag\": \"v0.1.0\"" releases/v0.1.0.json'
    expect: "1"
  - name: And the commit the tag names
    run: 'cd /home/learner/lab/capstone/shipping/day && grep -c "\"commit\": \"$(git rev-parse v0.1.0^{commit})\"" releases/v0.1.0.json'
    expect: "1"
  - name: The commit carries exactly one release note
    run: 'cd /home/learner/lab/capstone/shipping/day && git notes --ref=releases list | wc -l'
    expect: "1"
  - name: The release run checked the tag before it published
    run: 'cd /home/learner/lab/capstone/shipping/day && sh tools/releasable.sh v0.1.0 | grep -c "on main, green, and the tree it names says 0.1.0"'
    expect: "1"
  - name: The recorded digest is what the registry serves for the version
    run: 'cd /home/learner/lab/capstone/shipping/day && d=$(sh tools/released.sh v0.1.0 digest) && test -n "$d" && test "$d" = "$(crane digest 127.0.0.1:5001/yard/app:0.1.0)" && echo same'
    expect: "same"
  - name: Staging serves the release
    run: 'cd /home/learner/lab/capstone/shipping/day && sh tools/deployed.sh staging | grep -c "which is v0.1.0"'
    expect: "1"
  - name: Production serves the release
    run: 'cd /home/learner/lab/capstone/shipping/day && sh tools/deployed.sh production | grep -c "which is v0.1.0"'
    expect: "1"
  - name: Both environments serve the same digest
    run: 'cd /home/learner/lab/capstone/shipping/day && s=$(crane digest 127.0.0.1:5001/yard/app:staging) && test -n "$s" && test "$s" = "$(crane digest 127.0.0.1:5001/yard/app:production)" && echo same'
    expect: "same"
  - name: The saved line names the digest production serves
    run: 'cd /home/learner/lab/capstone/shipping && d=$(crane digest 127.0.0.1:5001/yard/app:production) && test -n "$d" && grep -c "$d" deployed.txt'
    expect: "1"
  - name: The origin holds the release note
    run: 'cd /home/learner/lab/capstone/shipping/day && git rev-parse --verify --quiet refs/notes/releases > /dev/null && test "$(git rev-parse refs/notes/releases)" = "$(git -C ../origin.git rev-parse refs/notes/releases)" && echo same'
    expect: "same"
  - name: And recorded accepting it
    run: 'grep -c "accept refs/notes/releases" /home/learner/lab/capstone/shipping/origin.git/policy.log'
    expect: "1"
  - name: The registry holds the version and both environments
    run: 'crane ls 127.0.0.1:5001/yard/app | sort | paste -sd, -'
    expect: "0.1.0,production,staging"
  - name: The tag the origin kept is signed
    run: 'cd /home/learner/lab/capstone/shipping/origin.git && git cat-file -p refs/tags/v0.1.0 | grep -c "BEGIN PGP SIGNATURE"'
    expect: "1"
setup: |
  RELEASE_DIR=/home/learner/lab/capstone/shipping
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/capstone/shipping
  export GNUPGHOME=$D/keyring
  cd $D/day
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/publish.sh HEAD
  git push origin refs/notes/pipeline
  git tag -s v0.1.0 -m "release v0.1.0: a health endpoint the deployment can probe"
  git push origin v0.1.0
  sh tools/release-event.sh v0.1.0
  act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/released.sh v0.1.0
  git push origin refs/notes/releases
  sh tools/promote.sh production v0.1.0
  sh tools/deployed.sh production > $D/deployed.txt 2>&1
  cat $D/deployed.txt
```

```task
id: release-written-once
title: Prove the release is a digest and a name is not
goal: |
  `~/lab/capstone/pinning` holds the same lab, untouched.

  Ship `v0.1.0` the way the previous task did, with production promoted to it. Then show the two things the rules are for.

  First the registry: rebuild the same commit with `--no-cache` and push it as `127.0.0.1:5001/yard/app:0.1.0`, so the version's name in the registry moves. Write two lines to `drift.txt` in the lab directory — the digest the registry now serves for `0.1.0`, then the digest the release recorded — and leave production serving the release.

  Then the origin: move the local tag to a new commit and try to push it with `--force`, and try to delete the release at the origin. Save both streams of both pushes to `refusals.txt`, in that order. Put the clone back afterwards, with `main` and the tag the origin has.
hints:
  - 'A rebuild of the same source is different bytes, so it is a different digest. `--no-cache` makes that certain.'
  - '`tools/released.sh <tag> digest` prints one line and nothing else.'
  - 'Git refuses to move a remote tag on its own, so the refusal you want needs `--force`.'
  - 'The delete form of a push is an empty source: `git push origin :refs/tags/<tag>`.'
  - '`git fetch origin --tags` brings the release back after you delete your own copy.'
checks:
  - name: The release tag at the origin still names the commit the note is on
    run: 'cd /home/learner/lab/capstone/pinning/origin.git && test "$(git rev-parse refs/tags/v0.1.0^{commit})" = "$(git notes --ref=releases list | cut -d" " -f2)" && echo same'
    expect: "same"
  - name: The move was refused by the written-once rule
    run: 'grep -c "already names .*a release tag is written once" /home/learner/lab/capstone/pinning/refusals.txt'
    expect: "1"
  - name: The delete was refused too
    run: 'grep -c "a release tag is written once and this origin does not delete one" /home/learner/lab/capstone/pinning/refusals.txt'
    expect: "1"
  - name: The origin logged both refusals
    run: 'grep -c "reject refs/tags/v0.1.0" /home/learner/lab/capstone/pinning/origin.git/policy.log'
    expect: "2"
  - name: And one acceptance
    run: 'grep -c "accept refs/tags/v0.1.0" /home/learner/lab/capstone/pinning/origin.git/policy.log'
    expect: "1"
  - name: The registry's version name no longer serves the release
    run: 'cd /home/learner/lab/capstone/pinning/day && n=$(crane digest 127.0.0.1:5001/yard/app:0.1.0) && test -n "$n" && test "$n" != "$(sh tools/released.sh v0.1.0 digest)" && echo moved'
    expect: "moved"
  - name: The saved file holds two different digests
    run: 'cd /home/learner/lab/capstone/pinning && test "$(grep -c "^sha256:" drift.txt)" = 2 && sort -u drift.txt | wc -l'
    expect: "2"
  - name: Its first line is what the registry serves for the version
    run: 'cd /home/learner/lab/capstone/pinning && n=$(crane digest 127.0.0.1:5001/yard/app:0.1.0) && test -n "$n" && test "$(head -1 drift.txt)" = "$n" && echo same'
    expect: "same"
  - name: Its second line is what the release recorded
    run: 'cd /home/learner/lab/capstone/pinning/day && d=$(sh tools/released.sh v0.1.0 digest) && test -n "$d" && test "$(sed -n 2p ../drift.txt)" = "$d" && echo same'
    expect: "same"
  - name: Production still serves the digest the release recorded
    run: 'cd /home/learner/lab/capstone/pinning/day && d=$(sh tools/released.sh v0.1.0 digest) && test -n "$d" && test "$d" = "$(crane digest 127.0.0.1:5001/yard/app:production)" && echo same'
    expect: "same"
  - name: And the tool still names the release it is serving
    run: 'cd /home/learner/lab/capstone/pinning/day && sh tools/deployed.sh production | grep -c "which is v0.1.0"'
    expect: "1"
  - name: The image production serves says the released revision
    run: 'cd /home/learner/lab/capstone/pinning/day && docker run --rm 127.0.0.1:5001/yard/app:production cat /usr/share/nginx/html/index.html | grep -c "^app 0.1.0 $(git rev-parse --short=12 v0.1.0^{commit})$"'
    expect: "1"
  - name: The clone holds the tag the origin has
    run: 'cd /home/learner/lab/capstone/pinning/day && test "$(git rev-parse v0.1.0)" = "$(git -C ../origin.git rev-parse refs/tags/v0.1.0)" && echo same'
    expect: "same"
  - name: And main is where the origin has it
    run: 'cd /home/learner/lab/capstone/pinning/day && test "$(grep -c "reject refs/tags/v0.1.0" ../origin.git/policy.log)" = 2 && test "$(git rev-parse HEAD)" = "$(git -C ../origin.git rev-parse refs/heads/main)" && echo same'
    expect: "same"
setup: |
  RELEASE_DIR=/home/learner/lab/capstone/pinning
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/capstone/pinning
  export GNUPGHOME=$D/keyring
  cd $D/day
  sh tools/event.sh
  act push -W .github/workflows/ci.yml --eventpath events/push.json -P self-hosted=-self-hosted --env REPO=$PWD
  sh tools/publish.sh HEAD
  git push origin refs/notes/pipeline
  git tag -s v0.1.0 -m "release v0.1.0: a health endpoint the deployment can probe"
  git push origin v0.1.0
  sh tools/release-event.sh v0.1.0
  act push -W .github/workflows/release.yml --eventpath events/tag.json -P self-hosted=-self-hosted --env REPO=$PWD
  git push origin refs/notes/releases
  sh tools/promote.sh production v0.1.0
  docker build -q --no-cache --build-arg VERSION=0.1.0 --build-arg REVISION=$(git rev-parse --short=12 "v0.1.0^{commit}") -t 127.0.0.1:5001/yard/app:0.1.0 .
  docker push -q 127.0.0.1:5001/yard/app:0.1.0
  crane digest 127.0.0.1:5001/yard/app:0.1.0 > $D/drift.txt
  sh tools/released.sh v0.1.0 digest >> $D/drift.txt
  git commit -q --allow-empty -m "release: a commit after the release"
  git tag -f -s v0.1.0 -m "release v0.1.0: moved"
  git push --force origin v0.1.0 > $D/refusals.txt 2>&1
  git push origin :refs/tags/v0.1.0 >> $D/refusals.txt 2>&1
  git reset -q --hard origin/main
  git tag -d v0.1.0
  git fetch origin --tags
  cat $D/drift.txt $D/refusals.txt
```

## Check yourself

```quiz
id: release-why-the-origin-names-its-own-keyring
question: "The tag rule in `pre-receive` verifies the pushed object by running `git verify-tag --raw` with `GNUPGHOME` set to the origin's own `release-keys` directory. Why name a keyring on the command instead of letting gpg use the one it would find?"
options:
  - id: a
    text: "Because a push over a local transport runs the hook with the pusher's environment, so an inherited `GNUPGHOME` would be the keyring of the person being checked"
    correct: true
  - id: b
    text: "Because `git verify-tag` cannot read a keyring unless `GNUPGHOME` is set explicitly"
    correct: false
  - id: c
    text: "Because the origin is a bare repository, and bare repositories have no home directory"
    correct: false
  - id: d
    text: "Because the keys have to live inside the repository for `git push` to send them with the tag"
    correct: false
explanation: |
  A hook is a program the receiving side runs, but over a local transport it is started by the pushing process and inherits that process's environment — `GNUPGHOME` included. A hook that let gpg find its own keyring would be asking the person it is checking which keys to trust, which is no check at all. Naming the origin's own `release-keys` directory on the command is what makes the verification the origin's.

  B is wrong: gpg has a default home, and `git verify-tag` works fine without the variable — that default is the problem here, not a limitation. C is wrong for the same reason: a bare repository is a directory like any other and the process still has a home; the issue is *whose* home it would be. D is wrong because keys are never sent by a push: the origin holds its copy of the public keys because somebody put them there, and the push carries only objects and refs.
```

```quiz
id: release-why-the-merge-needed-a-run
question: "The contribution's commit carried a green pipeline note, and the origin had already used that note to let `main` move onto the merge. Why did the origin still refuse the release tag for want of evidence?"
options:
  - id: a
    text: "Because the tag names the merge commit, which is a different commit with a different tree, and nothing had ever run against that combination"
    correct: true
  - id: b
    text: "Because a pipeline note expires, and the one on the contribution was already too old to release from"
    correct: false
  - id: c
    text: "Because notes do not follow a merge, so the evidence was lost when `main` moved"
    correct: false
  - id: d
    text: "Because the tag was signed, and a signed tag needs its own signed evidence note"
    correct: false
explanation: |
  Evidence in this project is attached to one commit by id, and the merge is its own commit: the first object in which the contribution's code and `main`'s code exist together. No run had ever seen that tree. The answer is the one the lesson takes — run the pipeline on `main` after the merge lands, publish it, and cut the release from a commit whose run has arrived.

  B is wrong: nothing in the hook or the readers looks at a note's age. C sounds right but is not what happened — the note on the contribution is exactly where it was, and `git notes --ref=pipeline list` still finds it; the merge simply never had one. D is wrong because the hook asks nothing about the evidence note's signature; it asks whether a note exists for that commit and whether `check-evidence.py` says it is green.
```

```quiz
id: release-why-promote-by-digest
question: "`tools/promote.sh` reads a digest out of the release note and points the environment at `yard/app@<digest>`, rather than at `yard/app:0.1.0`. What does the lesson's rebuild show about the difference?"
options:
  - id: a
    text: "The same commit rebuilt produced different bytes and a different digest, and pushing it moved the `0.1.0` name, while production kept serving the digest the release recorded"
    correct: true
  - id: b
    text: "A tag reference is slower to resolve than a digest reference, so promotion by name would delay the deployment"
    correct: false
  - id: c
    text: "The registry refuses to serve an image by tag once that tag has been overwritten, so a name-based deployment would break"
    correct: false
  - id: d
    text: "Promotion by name would have rebuilt the image in the environment, while promotion by digest copies the one that was tested"
    correct: false
explanation: |
  A tag in a registry is a mutable pointer, and the rebuild proved it: the same commit and the same build arguments produced `sha256:ad98115a...` where the release had recorded `sha256:fef0d7e8...`, and pushing it as `0.1.0` made that name mean something the project never released. Production was promoted to the digest, so it kept serving the released bytes, and `tools/deployed.sh` could still name the release it was serving.

  B is about speed, which is not the point and not true in any way that matters. C is wrong: the registry served `0.1.0` perfectly well after the overwrite — it just served something else, which is worse than breaking. D is wrong because `crane tag` never builds anything: promotion by either reference only adds a name, and the difference is whether that name can later be made to point elsewhere.
```

```quiz
id: release-two-layers-of-written-once
question: "After moving the local tag, `git push origin v0.1.0` was rejected without the origin's hook saying anything, and only `git push --force origin v0.1.0` produced the policy refusal. What does that tell you?"
options:
  - id: a
    text: "Git's own client refuses to update an existing remote tag, which is a convention `--force` overrides; the origin's refusal is the rule that cannot be overridden"
    correct: true
  - id: b
    text: "The first push never contacted the origin because the tag object was already there, so there was nothing to send"
    correct: false
  - id: c
    text: "`pre-receive` does not run for tag pushes unless the push is forced"
    correct: false
  - id: d
    text: "The hook refused the first push too, but git hides a hook's output unless the push was forced"
    correct: false
explanation: |
  Two layers, two different kinds of thing. The client knows a tag is meant to be a name that does not move, so it rejects the update itself with `! [rejected] (already exists)` and a hint — and `--force` is how you tell it you meant it. That forced push does reach the origin, where the hook compares the old value against zero, finds the tag already exists, and refuses. The convention lives in your copy of git; the rule lives at the origin.

  B is wrong: the local tag pointed at a new commit, so there was certainly something to send — the client declined to send it. C is wrong because `pre-receive` runs for every ref a push updates, tags included, as the four earlier refusals in this lesson show. D is wrong because a hook's `remote:` output is printed whenever a hook produces it, which is exactly how every other refusal in this lesson was read.
```
