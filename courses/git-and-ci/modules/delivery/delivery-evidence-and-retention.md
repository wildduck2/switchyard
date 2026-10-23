---
id: delivery-evidence-and-retention
title: "Delivery evidence and retention"
summary: "A release leaves proof in three places that all die with the workspace: the run's log, the approval that let it out, and the signed record of what it was. This lesson packs those into one archive that carries its own checksums, audits a release out of that archive alone, forges one and watches the signature catch it — then prunes old evidence under a rule that refuses to delete what is in front, deletes the entire deployment, and puts the release back from the archive without building anything."
minutes: 120
objectives:
  - "Keep a local run's log at all, since nothing but a redirect makes one exist"
  - "Pack a release's manifest, signature, checksums, approval and run log into one archive that holds its own checksum file"
  - "Audit a release out of its archive through eight checks that each refuse for their own reason"
  - "Read `sha256sum -c` exactly: a changed byte, a missing file and a clean verify"
  - "Forge an archive with recomputed checksums and watch the signature be the thing that catches it"
  - "See which record in the bundle the signature does not cover, and what to do about it"
  - "Write a retention rule that refuses to delete the evidence for what is deployed"
  - "Restore a release from its archive after the deployment, the manifest and the local state are gone, and regenerate the one thing the archive did not keep"
sources:
  - title: "GNU coreutils: checking a file of checksums"
    url: https://www.gnu.org/software/coreutils/manual/html_node/md5sum-invocation.html
  - title: "git verify-tag"
    url: https://git-scm.com/docs/git-verify-tag
  - title: "git archive"
    url: https://git-scm.com/docs/git-archive
  - title: "GitHub Actions: usage limits, billing and administration"
    url: https://docs.github.com/en/actions/administering-github-actions/usage-limits-billing-and-administration
resources:
  - title: "NIST SP 800-92: guide to computer security log management"
    url: https://csrc.nist.gov/pubs/sp/800/92/final
    kind: docs
    note: "Why logs are kept, for how long, and what makes a retained log worth anything — the reasoning behind a retention rule, from people who audit them."
  - title: "OpenSSH: ssh-keygen"
    url: https://man.openbsd.org/ssh-keygen
    kind: reference
    note: "The `-Y sign` and `-Y verify` operations, the `-n` namespace, and the allowed-signers file format this lab verifies against."
  - title: "Google SRE: postmortem culture"
    url: https://sre.google/sre-book/postmortem-culture/
    kind: docs
    note: "An incident review is only as good as the record it can read. Written for teams, and a decent argument for keeping the boring files."
---

Every pipeline in this module has produced evidence and then left it lying in a working directory. A tarball and an image in `dist/` and a registry. A signed manifest in `release/`. An approval record in `approvals/`. A ledger line in `state/`. And a run log that exists only on whatever terminal happened to be in front of you.

Now ask the question an auditor asks, or a court, or you yourself three months from now when the question is *who approved this and what exactly went out*: which of those things will still be there? The image will, because a registry is a service somebody maintains. The tag will, because the repository is backed up. Everything else is in a directory on one machine, and a directory on one machine is one `rm -rf`, one lost laptop and one expired cloud runner away from nothing.

Hosted CI puts a clock on it too. GitHub keeps workflow logs and artifacts for ninety days by default — ninety-five days after a release you cannot see what its pipeline did, and the retention setting is an administrative option somebody may have turned down to seven. Locally the clock is harsher: a run log lives as long as the scrollback, which is to say it was never a record at all.

So this lesson is about the unglamorous half of delivery: collecting what proves a release, into something that can be moved, checked and thrown away deliberately rather than by accident. And then the only test that matters for any backup — deleting the real thing and putting it back.

## What the lab starts with

```console runnable
$ /bin/ls tools logs release approvals archive state
approvals:
sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211.prod

archive:
evidence-1.0.0.tar.gz
evidence-1.0.0.tar.gz.sha256
ledger.txt

logs:
release-1.0.0.log

release:
app-1.0.0.manifest
app-1.0.0.manifest.sig
app-1.0.0.sums

state:
deployed.txt
digest-1.0.0.txt
releases.txt

tools:
approve.sh
archive.sh
audit.sh
build.sh
deploy.sh
prune.sh
release.sh
restore.sh
tag-event.sh

$ wc -l tools/*.sh
   21 tools/approve.sh
   55 tools/archive.sh
   79 tools/audit.sh
   20 tools/build.sh
   34 tools/deploy.sh
   32 tools/prune.sh
   26 tools/release.sh
   15 tools/restore.sh
   18 tools/tag-event.sh
  300 total

$ cat state/releases.txt state/deployed.txt
1.0.0 sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211 3776692a545251b60d1999e00d8f7df279f15d29
1.0.0 sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211 healthy

$ curl -s http://127.0.0.1:8087/; curl -s http://127.0.0.1:8087/health
app 1.0.0 3776692a5452
ok

$ git tag -l; cat archive/ledger.txt
v1.0.0
v1.1.0
1.0.0 3eb932c15ce36183b58413bf9aa10328b0252c24d5f9f24204c6feea025c495f 1557

$ cat release/app-1.0.0.manifest; cat approvals/*
version 1.0.0
tag v1.0.0
commit 3776692a545251b60d1999e00d8f7df279f15d29
image sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211
sums 192a340c3645d12448c2ed6d6032bda43fe8a0aa310f337182cf24c4d8a2e485
signer day@yard.example
digest sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211
version 1.0.0
commit 3776692a545251b60d1999e00d8f7df279f15d29
environment prod
approved-by ash@yard.example
```

Nine tools, three hundred lines of shell. Four of them are the pipeline from the previous lessons, shortened: `build.sh` makes a tarball and an image from one commit and records the digest, `release.sh` writes the checksum file and the signed manifest for a tag, `approve.sh` writes one approval, `deploy.sh` runs the digest a signed manifest names. The other five are this lesson: `archive.sh`, `audit.sh`, `prune.sh`, `restore.sh`, and `tag-event.sh` to write the event a tag push would have sent.

`1.0.0` is released, approved, archived and serving on `127.0.0.1:8087`, where it answers `app 1.0.0 3776692a5452` and `/health` says `ok`. `v1.1.0` is tagged and nothing has been done with it.

Look at the two records printed at the end, because every later check in this lesson is about one of them. The manifest is six lines: the version, the tag, the commit the tag points at, the image digest, the checksum of the checksum file, and the name of whoever signed it. The approval is five: the digest, the version, the commit, the environment, and who approved it. Between them they say what went out and who said it could — and both of them are plain files in a directory that nothing is protecting.

## The log that only exists if you keep it

```console runnable
$ cat .github/workflows/release.yml
name: release
on:
  push:
    tags: ["v*"]
jobs:
  release:
    runs-on: self-hosted
    steps:
      - name: this job releases the tag it was given
        run: |
          echo "the event says $GITHUB_REF ($GITHUB_REF_TYPE)"
          [ "$GITHUB_REF_TYPE" = tag ] || exit 1
      - name: build and release the version the tag names
        run: |
          cd "$REPO"
          v="${GITHUB_REF_NAME#v}"
          sh tools/build.sh "$v" "$GITHUB_REF_NAME"
          sh tools/release.sh "$v"
      - name: and put it behind the front door
        run: |
          cd "$REPO"
          sh tools/deploy.sh "${GITHUB_REF_NAME#v}"

$ cat events/tag-v1.1.0.json
{
  "ref": "refs/tags/v1.1.0",
  "ref_type": "tag",
  "head_commit": { "id": "da39b35b93bd181c7034a55a02ac3fae7ca522d0" },
  "repository": { "full_name": "yard/app" }
}
```

The workflow is `on: push` with `tags: ["v*"]`, three steps, and a guard in the first one. The previous lesson established why that guard is there: on GitHub the ref filter decides whether a run starts at all, but `act` reads the filter and runs the job whatever ref the event names, so anything the job truly depends on has to be checked by the job. Here it depends on the ref being a tag, because the version it releases is `${GITHUB_REF_NAME#v}`.

The event file is what makes the run repeatable: `ref`, `ref_type`, the commit, the repository. `tools/tag-event.sh 1.1.0` wrote it from the tag itself, so the commit in it is the commit the tag points at and not whatever is checked out.

```console runnable
$ act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > logs/release-1.1.0.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Main|  \| |Job succeeded|Job failed" logs/release-1.1.0.log
[release/release] ⭐ Run Main this job releases the tag it was given
[release/release]   | the event says refs/tags/v1.1.0 (tag)
[release/release] ⭐ Run Main build and release the version the tag names
[release/release]   | built 1.1.0 from da39b35b93bd as sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a
[release/release]   | released 1.1.0: tag v1.1.0 and release/app-1.1.0.manifest, signed by day@yard.example
[release/release] ⭐ Run Main and put it behind the front door
[release/release]   | deployed 1.1.0: app 1.1.0 da39b35b93bd
[release/release] 🏁  Job succeeded

$ wc -l logs/*.log
  17 logs/release-1.0.0.log
  17 logs/release-1.1.0.log
  34 total

$ sh tools/approve.sh 1.1.0 prod
approved sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a for prod by ash@yard.example
```

That is the release of `1.1.0`, and the important part of the command is the least interesting-looking: `> logs/release-1.1.0.log 2>&1`. Without it, the eight lines that just scrolled past would be the only account of this release that ever existed, and they would be gone when the terminal closed. With it, there is a seventeen-line file on disk that records what the run was given (`the event says refs/tags/v1.1.0 (tag)`), what it built (`built 1.1.0 from da39b35b93bd as sha256:de7884217629…`), what it wrote and signed, where it went, and that the job succeeded.

This is a real asymmetry between local and hosted pipelines, and it cuts both ways. Hosted CI keeps the log for you, and takes it away on a schedule you may not control. Locally nothing keeps it, and nothing takes it away. The fix is the same in both cases: if the log matters, it belongs somewhere you chose, before the clock starts.

Then `approve.sh 1.1.0 prod` writes the approval, keyed by digest — `approvals/sha256:de7884217629….prod`, the same shape the promotion lesson used, because an approval that names a version instead of bytes approves whatever that version happens to mean later.

## One archive, and what goes in it

```console runnable
$ cat tools/archive.sh
#!/bin/sh
# archive.sh — everything that proves a release, in one archive that proves itself
set -e
v=${1:?archive.sh needs a version}
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "archive: there is no manifest for $v" >&2
	exit 1
}
[ -f "logs/release-$v.log" ] || {
	echo "archive: there is no run log for $v; a release nobody recorded is not evidence" >&2
	exit 1
}
d=$(sed -n 's/^image //p' "$m")
rm -rf "evidence/$v"
mkdir -p "evidence/$v/approvals" archive
cp "$m" "$m.sig" "release/app-$v.sums" "evidence/$v/"
cp "logs/release-$v.log" "evidence/$v/run.log"
n=0
for a in approvals/"$d".*; do
	if [ -f "$a" ]; then
		cp "$a" "evidence/$v/approvals/"
		n=$((n + 1))
	fi
done
[ "$n" -gt 0 ] || {
	echo "archive: nothing has approved $d; an unapproved release is not evidence of a decision" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'image %s\n' "$d"
	printf 'approvals %s\n' "$n"
	printf 'archived-at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "evidence/$v/index.txt"
(
	cd "evidence/$v"
	find . -type f | sed 's|^\./||' | sort > ../../.files
	: > evidence.sums
	while read -r f; do sha256sum "$f" >> evidence.sums; done < ../../.files
)
files=$(wc -l < .files | tr -d ' ')
rm -f .files
tar -czf "archive/evidence-$v.tar.gz" -C evidence "$v"
rm -rf "evidence/$v"
rmdir evidence 2> /dev/null || true
sha256sum "archive/evidence-$v.tar.gz" > "archive/evidence-$v.tar.gz.sha256"
# the ledger is an index of the archives that exist, one line each, oldest first
if [ -f archive/ledger.txt ]; then
	grep -v "^$v " archive/ledger.txt > archive/ledger.new || true
	mv archive/ledger.new archive/ledger.txt
fi
printf '%s %s %s\n' "$v" "$(cut -d' ' -f1 < "archive/evidence-$v.tar.gz.sha256")" \
	"$(wc -c < "archive/evidence-$v.tar.gz" | tr -d ' ')" >> archive/ledger.txt
printf 'archived %s: %s files in archive/evidence-%s.tar.gz\n' "$v" "$files" "$v"
```

Fifty-five lines, and the only interesting decisions are about what to include and how to make the thing self-checking.

The two refusals come first. No manifest for this version and there is nothing to archive — the version was never released. No run log and it refuses too, with the sentence that explains the whole tool: *a release nobody recorded is not evidence*. That is a policy, not a technical requirement; it would be easy to archive a manifest and a signature and call it done. The refusal is there because a bundle that can tell you what went out but not what produced it answers half the questions an incident review asks.

Then the approvals. `for a in approvals/"$d".*` collects every approval naming this release's digest, across environments — `staging` and `prod` would both be in here — and `[ "$n" -gt 0 ]` refuses a release that nothing has approved. The digest is read out of the manifest rather than taken on the caller's word, so the approvals in the bundle are necessarily approvals of the image the manifest names.

`index.txt` is four lines of metadata: version, image, how many approvals, and `archived-at` in UTC. It is the one file in the bundle whose contents depend on when the archiving happened rather than what is being archived.

The self-checking part is five lines:

- `find . -type f | sed 's|^\./||' | sort` lists every file in the staging directory as a relative path, sorted, which makes the checksum file deterministic in order.
- `while read -r f; do sha256sum "$f" >> evidence.sums; done` hashes each one. Relative paths matter here: `sha256sum -c` resolves the names in a checksum file against the current directory, so a bundle whose checksums say `app-1.1.0.manifest` can be verified from anywhere it is unpacked, and one whose checksums said `/home/learner/lab/…` could only ever be verified in the directory it came from.
- `tar -czf archive/evidence-$v.tar.gz -C evidence "$v"` packs the directory, named by version so the unpacked bundle lands in its own folder.
- `sha256sum archive/evidence-$v.tar.gz > archive/evidence-$v.tar.gz.sha256` hashes the archive itself.

So there are two layers of checksums and they do different work. `evidence.sums` inside says *these are the files that went in*. The `.sha256` outside says *this is the archive that was written*. You need both: the inner one survives the archive being unpacked, copied and re-packed, and the outer one is what tells you the file on disk now is the file you made then — which is the question you actually have when you find an archive on a backup drive.

The last thing it writes is the ledger line: version, the archive's hash, the archive's size in bytes. The ledger is an index of the archives that exist, one line per version, oldest first — which is why `archive.sh` removes any existing line for the version before appending. Archiving a release twice replaces its entry rather than adding a second one.

```console runnable
$ sh tools/archive.sh 1.1.0
archived 1.1.0: 6 files in archive/evidence-1.1.0.tar.gz

$ cat archive/ledger.txt
1.0.0 3eb932c15ce36183b58413bf9aa10328b0252c24d5f9f24204c6feea025c495f 1557
1.1.0 3795e6eec2a1202b6e7d1031d6c1d94c03ce28afbf43af108b22e9a7dd042753 1554

$ tar -tzf archive/evidence-1.1.0.tar.gz
1.1.0/
1.1.0/run.log
1.1.0/index.txt
1.1.0/evidence.sums
1.1.0/app-1.1.0.manifest.sig
1.1.0/approvals/
1.1.0/approvals/sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a.prod
1.1.0/app-1.1.0.manifest
1.1.0/app-1.1.0.sums

$ tar -xzOf archive/evidence-1.1.0.tar.gz 1.1.0/index.txt
version 1.1.0
image sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a
approvals 1
archived-at 2026-10-21T16:33:16Z

$ tar -xzOf archive/evidence-1.1.0.tar.gz 1.1.0/evidence.sums
6bc7829215a829a9cd1f38f56f3d8d505cdb36f7a2b40e1ea6fba546e8829413  app-1.1.0.manifest
9fd7cc116e72a16c4381895069d8b352312e8aaabf4f6d4bad66ba888092bfe9  app-1.1.0.manifest.sig
fd7a59acadcf214604f1dc5897ed89cbce7697ec9742703757fcd97b232ffd79  app-1.1.0.sums
02372ffb6ca2f842f83e627247f9f79d36a2d41063a53e1272b1243b81333a15  approvals/sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a.prod
90f172e39908382daa5d34c86c52eea6b6fdcaeefe117dfba76ba3ea4ec12014  index.txt
fd27ac7f7d302a1aad459c8c2e2377b735c6d45f9389c3cf634776b6241e0ffe  run.log

$ cat archive/evidence-1.1.0.tar.gz.sha256
3795e6eec2a1202b6e7d1031d6c1d94c03ce28afbf43af108b22e9a7dd042753  archive/evidence-1.1.0.tar.gz
```

`archived 1.1.0: 6 files in archive/evidence-1.1.0.tar.gz`, and the ledger now has two lines. The whole bundle is 1554 bytes, which is worth noticing: a release's evidence is tiny. The image is megabytes and lives in a registry; the proof that it is the right image is a kilobyte and a half, and nobody keeping a kilobyte and a half for ten years will notice the cost.

`tar -tzf` lists what is in it: the manifest and its signature, the checksum file for the release, the approval under `approvals/`, `index.txt`, and `run.log` — the run log, renamed, because inside the bundle it is *this release's* log and does not need a version in its name.

`evidence.sums` has one line per file and that is the file `sha256sum -c` reads. Note that the long filename with the colons in it — `approvals/sha256:de7884217629….prod` — goes through all of this unharmed; `sha256sum` splits its lines on the two spaces after the hash, so a filename containing a colon is not a problem, though a filename containing a newline would be.

## Auditing a release out of its archive

```console runnable
$ cat tools/audit.sh
#!/bin/sh
# audit.sh — read a release out of its archive, and take nothing else on trust
set -e
v=${1:?audit.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
W=$(pwd)
a="archive/evidence-$v.tar.gz"
[ -f "$a" ] || {
	echo "audit: there is no archive for $v" >&2
	exit 1
}

# 1 — the archive is the archive that was written down
sha256sum -c "$a.sha256" || {
	echo "audit: $a is not the archive that was recorded" >&2
	exit 1
}

# 2 — unpack it somewhere that is not the workspace
rm -rf "audit/$v"
mkdir -p audit
tar -xzf "$a" -C audit
cd "audit/$v"

# 3 — every file in it is the file that went in
sha256sum -c evidence.sums > /dev/null || {
	echo "audit: the archive's own checksums do not match what is in it" >&2
	exit 1
}
printf 'ok  %s files match the checksums inside the archive\n' "$(wc -l < evidence.sums | tr -d ' ')"

# 4 — the manifest in the archive is signed by this project
m="app-$v.manifest"
ssh-keygen -Y verify -f "$W/$KEYS/allowed_signers" -I "$(sed -n 's/^signer //p' "$m")" \
	-n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "audit: the manifest in the archive is not signed by anyone this project trusts" >&2
	exit 1
}
printf 'ok  the archived manifest is signed by %s\n' "$(sed -n 's/^signer //p' "$m")"

# 5 — an approval in the archive names the digest the manifest names
d=$(sed -n 's/^image //p' "$m")
if ! grep -l "^digest $d$" approvals/* > /dev/null 2>&1; then
	echo "audit: no approval in the archive names $d" >&2
	exit 1
fi
printf 'ok  %s approves %s\n' "$(sed -n 's/^approved-by //p' approvals/* | sort -u | tr '\n' ' ' | sed 's/ $//')" "$v"

# 6 — the run that made it was recorded
grep -q "Job succeeded" run.log || {
	echo "audit: the run log in the archive does not record a successful run" >&2
	exit 1
}
printf 'ok  the run log records a job that succeeded, %s lines of it\n' "$(wc -l < run.log | tr -d ' ')"

cd "$W"

# 7 — the tag the archive names is still signed, and still points where it said
t=$(sed -n 's/^tag //p' "audit/$v/app-$v.manifest")
c=$(sed -n 's/^commit //p' "audit/$v/app-$v.manifest")
git verify-tag "$t" > /dev/null 2>&1 || {
	echo "audit: the source tag $t is missing or not signed" >&2
	exit 1
}
[ "$(git rev-parse --verify --quiet "$t^{commit}")" = "$c" ] || {
	echo "audit: $t no longer points at $c" >&2
	exit 1
}
printf 'ok  %s is signed and still points at %s\n' "$t" "$(git rev-parse --short=12 "$c")"

# 8 — and the registry still has the bytes it is all about
crane manifest --insecure "$REGISTRY/app@$d" > /dev/null 2>&1 || {
	echo "audit: the registry no longer has $d" >&2
	exit 1
}
printf 'ok  the registry still serves %s\n' "$d"

printf 'audit: %s is fully attested\n' "$v"
```

Eight checks, each with its own refusal, and the ordering is the design. Read it as a question each step answers:

1. **Is this the archive that was recorded?** `sha256sum -c "$a.sha256"` — the outer check, and it is first because everything else in the tool reads this file. The output of this one is not suppressed: `sha256sum` is better at saying what went wrong than any wrapper around it.
2. **Unpack it somewhere that is not the workspace.** `rm -rf "audit/$v"` then `tar -xzf "$a" -C audit` puts the bundle in `audit/1.1.0/`. The point of the separate directory is that nothing read from here can be confused with the live files in `release/` — an audit that reads the workspace is an audit of the workspace.
3. **Is every file in it the file that went in?** `sha256sum -c evidence.sums` from inside the unpacked bundle, output sent to `/dev/null` because the tool prints its own count: `ok  6 files match the checksums inside the archive`.
4. **Is the manifest signed by somebody this project trusts?** `ssh-keygen -Y verify` against `../keys/allowed_signers`, with the signer read out of the manifest and the `file` namespace that signed it. This is the only check in the tool that cannot be satisfied by rewriting files, and the next section is about exactly that.
5. **Does an approval in the bundle name the digest the manifest names?** `grep -l "^digest $d$" approvals/*`, anchored at both ends so a partial digest cannot match.
6. **Was the run recorded?** `grep -q "Job succeeded" run.log`. A log that shows a failed run, or no log at all, means this bundle is evidence of something other than a successful release.
7. **Is the tag still signed, and does it still point where the manifest said?** `git verify-tag` and a comparison against the commit in the manifest. This is the step that reaches outside the bundle into the repository, and it is how a bundle is tied to source history rather than just to bytes.
8. **Does the registry still have the image?** `crane manifest --insecure` on the digest. This can fail for a reason that is nobody's fault — a retention policy on the registry — and when it does, the bundle is still proof of what the release was; it is just proof of something you can no longer deploy.

```console runnable
$ sh tools/audit.sh 1.1.0
archive/evidence-1.1.0.tar.gz: OK
ok  6 files match the checksums inside the archive
ok  the archived manifest is signed by day@yard.example
ok  ash@yard.example approves 1.1.0
ok  the run log records a job that succeeded, 17 lines of it
ok  v1.1.0 is signed and still points at da39b35b93bd
ok  the registry still serves sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a
audit: 1.1.0 is fully attested

$ git verify-tag v1.1.0
Good "git" signature for day@yard.example with ED25519 key SHA256:HVkRqxnW0yk/ZCDxzbgd5yL5xLE7YZle+dK6QpOtrmM
```

`sha256sum`'s own `OK` for the archive, six `ok` lines from the tool, and a verdict — eight checks and seven lines, because the unpacking in the middle has nothing to report when it works. Then `git verify-tag v1.1.0` on its own, to see what step 7 is doing with its output hidden: *Good "git" signature for day@yard.example with ED25519 key SHA256:HVkRqxnW0yk…*. That is the same check [[signing-and-releases]] introduced, running here against a tag made minutes ago and verified from the archive's claim about it.

## A changed byte

```console runnable
$ cp archive/evidence-1.1.0.tar.gz ../kept.tar.gz; printf "x" >> archive/evidence-1.1.0.tar.gz

$ sh tools/audit.sh 1.1.0
archive/evidence-1.1.0.tar.gz: FAILED
sha256sum: WARNING: 1 computed checksum did NOT match
audit: archive/evidence-1.1.0.tar.gz is not the archive that was recorded

$ cp ../kept.tar.gz archive/evidence-1.1.0.tar.gz; sh tools/audit.sh 1.1.0 | tail -n 1
audit: 1.1.0 is fully attested
```

`printf "x" >>` appends a single byte to the archive. `sha256sum -c` says `FAILED`, adds `WARNING: 1 computed checksum did NOT match`, and the tool stops at the first gate with `audit: archive/evidence-1.1.0.tar.gz is not the archive that was recorded`.

That is the cheapest and most common thing a checksum catches, and it is almost never malice. Archives get truncated by a full disk, corrupted by a bad copy, re-compressed by something helpful in an email gateway, or mangled by a transfer that treated them as text. The refusal is the same either way, and it is specific: not *this bundle is bad* but *this file is not the file the ledger describes*. Putting the kept copy back makes the audit pass again, unchanged.

## A forged one

```console runnable
$ rm -rf ../forge; mkdir -p ../forge; tar -xzf archive/evidence-1.1.0.tar.gz -C ../forge

$ (cd ../forge/1.1.0 && sed -i "s/^commit .*/commit 0000000000000000000000000000000000000000/" app-1.1.0.manifest && find . -type f ! -name evidence.sums | sed "s|^\./||" | sort | xargs sha256sum > evidence.sums)

$ tar -czf archive/evidence-1.1.0.tar.gz -C ../forge 1.1.0; sha256sum archive/evidence-1.1.0.tar.gz > archive/evidence-1.1.0.tar.gz.sha256

$ sh tools/audit.sh 1.1.0
archive/evidence-1.1.0.tar.gz: OK
ok  6 files match the checksums inside the archive
audit: the manifest in the archive is not signed by anyone this project trusts
```

This is the interesting attack, and it is the one a checksum file cannot survive on its own. Unpack the bundle, change the commit in the manifest to forty zeros, and then — the part that matters — recompute `evidence.sums` over the modified files, re-pack, and rewrite the outer `.sha256` as well. Everything a hash can check now agrees with everything else. The archive matches its recorded hash. The files match the checksums inside the archive.

And then step 4: `audit: the manifest in the archive is not signed by anyone this project trusts`.

Hashes establish that a set of bytes has not changed since somebody wrote down their hash. They say nothing whatsoever about who wrote down the hash, which means a hash chain can always be rebuilt by anyone who can rewrite the whole chain. The signature is a different kind of statement — *this content was signed by the holder of this key* — and it cannot be regenerated by someone who does not hold the key. One signature at the root is what makes the rest of the chain worth anything, which is the same structure a signed tag gives a repository and a signed commit gives a review.

## What the signature does not cover

```console runnable
$ sh tools/archive.sh 1.1.0; rm -rf ../forge; mkdir -p ../forge; tar -xzf archive/evidence-1.1.0.tar.gz -C ../forge
archived 1.1.0: 6 files in archive/evidence-1.1.0.tar.gz

$ (cd ../forge/1.1.0 && sed -i "s/^approved-by .*/approved-by nobody@yard.example/" approvals/* && find . -type f ! -name evidence.sums | sed "s|^\./||" | sort | xargs sha256sum > evidence.sums)

$ tar -czf archive/evidence-1.1.0.tar.gz -C ../forge 1.1.0; sha256sum archive/evidence-1.1.0.tar.gz > archive/evidence-1.1.0.tar.gz.sha256

$ sh tools/audit.sh 1.1.0
archive/evidence-1.1.0.tar.gz: OK
ok  6 files match the checksums inside the archive
ok  the archived manifest is signed by day@yard.example
ok  nobody@yard.example approves 1.1.0
ok  the run log records a job that succeeded, 17 lines of it
ok  v1.1.0 is signed and still points at da39b35b93bd
ok  the registry still serves sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a
audit: 1.1.0 is fully attested

$ sh tools/archive.sh 1.1.0; sh tools/audit.sh 1.1.0 | tail -n 2
archived 1.1.0: 6 files in archive/evidence-1.1.0.tar.gz
ok  the registry still serves sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a
audit: 1.1.0 is fully attested
```

Same procedure, one line different: instead of the manifest, the forgery edits the approval, changing `approved-by` to `nobody@yard.example`. Checksums recomputed, archive re-packed, outer hash rewritten.

`audit: 1.1.0 is fully attested` — and on the way there, in the middle of eight `ok` lines, `ok  nobody@yard.example approves 1.1.0`.

Nothing in this lab is broken. The audit does exactly what it was built to do, and the limit it just demonstrated is a limit of the design, which is worth stating plainly: **only the manifest is signed, so only the manifest is protected.** The approval is a file somebody's script wrote, and anybody who can write files can write a different one. The tool reports who approved, and that report is as trustworthy as the place the file came from and no more.

There are three honest responses, and they are all in use somewhere:

- **Sign the approvals too.** `approve.sh` would gain two lines — `ssh-keygen -Y sign` with the approver's own key — and `audit.sh` would verify each approval against an allowed-signers file listing who may approve for each environment. This is the right fix for a lab like this one, and the reason the digest-keyed filename matters: the thing signed is a statement about bytes.
- **Name the approvals in the manifest.** The manifest is signed and names the checksum file; it could equally name the approval digests, and then changing an approval would break step 3 against a signed value. This is what an in-toto layout or an SLSA attestation does: one signed statement that enumerates everything else.
- **Keep the platform's record.** On a hosted runner the approval is an entry in an audit log that the approver's account authenticated into, and no file in your bundle is the original. The archive holds a copy for convenience; the original is somewhere you cannot rewrite, which is most of the value of a hosted approval gate.

The third is why this lesson keeps the approval record at all, even unsigned. An audit log you do not control is excellent evidence and useless in a hurry, because getting at it means an API token and somebody's permission. A copy in the bundle is what you read first; the platform's record is what you fall back on when the copy is disputed. What you must not do is mistake the copy for proof.

## Retention that refuses

```console runnable
$ cat tools/prune.sh
#!/bin/sh
# prune.sh — keep the newest archives, and never the evidence for what is running
set -e
keep=${1:?prune.sh needs a number of archives to keep}
[ -f archive/ledger.txt ] || {
	echo "prune: nothing has been archived" >&2
	exit 1
}
live=""
if [ -f state/deployed.txt ]; then
	live=$(grep " healthy$" state/deployed.txt | tail -n 1 | cut -d' ' -f1)
fi
total=$(wc -l < archive/ledger.txt | tr -d ' ')
drop=$((total - keep))
kept() { cut -d' ' -f1 < archive/ledger.txt | tr '\n' ' ' | sed 's/ $//'; }
if [ "$drop" -le 0 ]; then
	printf 'prune: nothing to remove, keeping %s\n' "$(kept)"
	exit 0
fi
old=$(head -n "$drop" archive/ledger.txt | cut -d' ' -f1)
for v in $old; do
	if [ "$v" = "$live" ]; then
		echo "prune: $v is what is deployed; its evidence is not expendable" >&2
		exit 1
	fi
done
for v in $old; do
	rm -f "archive/evidence-$v.tar.gz" "archive/evidence-$v.tar.gz.sha256"
	printf 'removed the evidence for %s\n' "$v"
done
sed -i "1,${drop}d" archive/ledger.txt
printf 'prune: kept %s\n' "$(kept)"
```

Thirty-two lines, and almost all of it is the refusal. The rule is "keep the newest N" — `drop=$((total - keep))`, the oldest `drop` lines of the ledger — with one exception that makes the tool safe to run from a timer: whatever is deployed now is not expendable.

`live` comes from the deployment ledger: the last line whose state is `healthy`, which is the release currently in front. The loop that checks it runs *before* the loop that deletes anything, so a refusal leaves every archive in place. That ordering is the difference between a retention script you can run unattended and one you run and then check.

```console runnable
$ sh tools/deploy.sh 1.0.0
deployed 1.0.0: app 1.0.0 3776692a5452

$ cat state/deployed.txt
1.0.0 sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211 healthy
1.1.0 sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a healthy
1.0.0 sha256:91e9b5d2d976a9858c681d71fefb709f14420a4abeb1e82c4945d71651f6e211 healthy

$ sh tools/prune.sh 1
prune: 1.0.0 is what is deployed; its evidence is not expendable

$ /bin/ls archive
evidence-1.0.0.tar.gz
evidence-1.0.0.tar.gz.sha256
evidence-1.1.0.tar.gz
evidence-1.1.0.tar.gz.sha256
ledger.txt
```

Deploy `1.0.0` — a rollback, exactly as the previous lesson did it — and the deployment ledger now ends with `1.0.0 … healthy` again, three lines in and the newest one pointing back to the oldest release. Now `prune.sh 1` would keep `1.1.0` and delete `1.0.0`, which is the version serving traffic: `prune: 1.0.0 is what is deployed; its evidence is not expendable`, exit 1, nothing removed.

This is the failure mode worth designing against, because it is so easy to arrive at by accident. Retention rules are written in terms of age, and rollbacks make the oldest thing the most important thing. A six-month-old release that a rollback has just put back in production is exactly the release you will be asked about, and a retention timer that ran yesterday is exactly the reason you cannot answer.

```console runnable
$ sh tools/deploy.sh 1.1.0
deployed 1.1.0: app 1.1.0 da39b35b93bd

$ sh tools/prune.sh 1
removed the evidence for 1.0.0
prune: kept 1.1.0

$ cat archive/ledger.txt; /bin/ls archive
1.1.0 3795e6eec2a1202b6e7d1031d6c1d94c03ce28afbf43af108b22e9a7dd042753 1554
evidence-1.1.0.tar.gz
evidence-1.1.0.tar.gz.sha256
ledger.txt

$ sh tools/audit.sh 1.0.0
audit: there is no archive for 1.0.0

$ sh tools/prune.sh 1
prune: nothing to remove, keeping 1.1.0
```

Deploy `1.1.0` again and the same command does the work it was asked to do: `removed the evidence for 1.0.0`, `prune: kept 1.1.0`, one line left in the ledger, two files gone from `archive/`.

And then the cost, stated by the tool that used to be able to answer: `audit: there is no archive for 1.0.0`. Not *failed*, not *tampered*: there is nothing to check. The image is still in the registry and the tag is still in the repository and the manifest is still in `release/`, so plenty is still knowable about `1.0.0` — but the run that produced it, the approval that let it out and the self-checking bundle that tied those together are gone, by a decision somebody made when they chose the number `1`.

Running `prune.sh 1` again says `prune: nothing to remove, keeping 1.1.0`, which is what a retention timer firing every night should say three hundred and sixty-four times a year.

## The drill

A backup nobody has restored is a hypothesis. The only way to know whether a release's evidence is enough is to destroy what it is evidence of and try to come back.

```console runnable
$ cat tools/restore.sh
#!/bin/sh
# restore.sh — put a release back out of its archive: the evidence first, then the deployment
set -e
v=${1:?restore.sh needs a version}
sh tools/audit.sh "$v" > /dev/null 2>&1 || {
	echo "restore: $v did not audit; nothing was restored" >&2
	exit 1
}
mkdir -p release state
cp "audit/$v/app-$v.manifest" "audit/$v/app-$v.manifest.sig" "audit/$v/app-$v.sums" release/
d=$(sed -n 's/^image //p' "release/app-$v.manifest")
printf '%s\n' "$d" > "state/digest-$v.txt"
printf 'restored the evidence for %s: manifest, signature and checksums\n' "$v"
sh tools/deploy.sh "$v"
printf 'restore: %s is serving again, out of its archive and the registry\n' "$v"
```

Fifteen lines, and the first one is the whole idea: `restore.sh` runs `audit.sh` and stops if it refuses. Restoring from an archive you have not verified is how a corrupted backup becomes a corrupted production system. Then it copies the manifest, the signature and the checksum file out of the *audited* unpacked bundle into `release/`, writes `state/digest-$v.txt` from the manifest's digest, and calls `deploy.sh` — which verifies the signature again before it starts anything, because it has no reason to trust `release/` either.

```console runnable
$ docker rm -f app-kept; rm -rf release state dist audit
app-kept

$ /bin/ls
Dockerfile
README.md
approvals
archive
events
logs
src
tools

$ curl -sS -m 2 http://127.0.0.1:8087/
curl: (7) Failed to connect to 127.0.0.1 port 8087 after 0 ms: Could not connect to server
```

Now the damage: the container is gone, and `release/`, `state/` and `dist/` with it — the manifest, the signature, the checksum file, both ledgers, the recorded digest and the source tarball. `audit/` is gone too, so there is no unpacked copy lying around to cheat with. What is left in the working directory is the source, the tools, the approvals, the logs and `archive/`. The front door answers `curl: (7) Failed to connect`.

```console runnable
$ sh tools/restore.sh 1.1.0
restored the evidence for 1.1.0: manifest, signature and checksums
deployed 1.1.0: app 1.1.0 da39b35b93bd
restore: 1.1.0 is serving again, out of its archive and the registry

$ curl -s http://127.0.0.1:8087/; curl -s http://127.0.0.1:8087/health
app 1.1.0 da39b35b93bd
ok

$ /bin/ls release state; cat state/digest-1.1.0.txt
release:
app-1.1.0.manifest
app-1.1.0.manifest.sig
app-1.1.0.sums

state:
deployed.txt
digest-1.1.0.txt
sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a

$ crane digest --insecure 127.0.0.1:5000/app:1.1.0
sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a

$ docker ps --format "{{.Names}}  {{.Image}}"
app-kept  127.0.0.1:5000/app
reg  registry:3
```

One command. `restore.sh 1.1.0` audits the archive, puts three files back in `release/`, writes the digest into `state/`, verifies the signature, starts the image **by digest** from the registry, waits for `/health`, and reports. The front door is serving `app 1.1.0 da39b35b93bd` again, with the same digest as before: `sha256:de7884217629…`, which `crane digest` confirms is still what the registry serves for the tag `1.1.0`.

Nothing was built. There was no commit to check out, no Dockerfile read, no layer pushed — and that is the only reason this restore is believable. A restore that rebuilds is not a restore; it is a new release that has never been approved, wearing an old version number.

## What the archive deliberately does not keep

```console runnable
$ cat release/app-1.1.0.sums; sha256sum -c release/app-1.1.0.sums
78bfef7324d686e286a552d49070b5497208fb59f553f9f6029e14f11245c230  dist/app-1.1.0.tar.gz
sha256sum: dist/app-1.1.0.tar.gz: No such file or directory
dist/app-1.1.0.tar.gz: FAILED open or read
sha256sum: WARNING: 1 listed file could not be read

$ mkdir -p dist; git archive --format=tar.gz --prefix="app-1.1.0/" "$(git rev-parse v1.1.0^{commit})" > dist/app-1.1.0.tar.gz; sha256sum -c release/app-1.1.0.sums
dist/app-1.1.0.tar.gz: OK

$ git archive --format=tar.gz --prefix="app-1.1.0/" v1.1.0 | sha256sum
78bfef7324d686e286a552d49070b5497208fb59f553f9f6029e14f11245c230  -
```

`release/app-1.1.0.sums` came back from the bundle, and running it finds nothing to check: `sha256sum: dist/app-1.1.0.tar.gz: No such file or directory`, then `FAILED open or read` and `WARNING: 1 listed file could not be read`. Note that these are two different `sha256sum -c` failures and they mean different things — `FAILED` is a file whose contents changed, `FAILED open or read` is a file that is not there. A verification script that treats them the same will eventually tell somebody that their release was tampered with when in fact somebody moved a directory.

The archive never held the tarball. That was a choice: the bundle keeps the things that cannot be regenerated — the log of a run that happened once, the approval somebody gave once, the signature over the record — and leaves out the one thing that can be made again from a source of truth that is already backed up. `git archive --format=tar.gz --prefix="app-1.1.0/"` on the tag's commit regenerates it, and `sha256sum -c` then says `OK`: byte for byte the tarball the release was signed against. Archiving the tag object rather than the commit gives the same bytes — `78bfef7324d6…` either way — because `git archive` resolves the tag to its commit and the content of a commit is fixed.

That is the division of labour worth taking away. The registry holds the image. The repository holds the source, the tag and — through `git archive` — any source artifact derived from them. The evidence archive holds what nothing else does. If you cannot regenerate your artifact from a tag, then it belongs in the bundle too, and the bundle stops being a kilobyte.

And the harder case: if the *registry* loses the image, the archive proves exactly what you lost — which version, which digest, approved by whom, built by which run — and cannot bring it back. Keeping the image is a separate job with separate tools: a registry with replication, or `crane pull` into cold storage, or an image kept in a mirror. The same question applies to the repository itself, and [[bundles-and-backups]] answers it with `git bundle`, which is the one file that holds history the way this archive holds evidence.

```console runnable
$ git tag -l; cat archive/ledger.txt
v1.0.0
v1.1.0
1.1.0 3795e6eec2a1202b6e7d1031d6c1d94c03ce28afbf43af108b22e9a7dd042753 1554

$ tail -n 3 state/deployed.txt
1.1.0 sha256:de7884217629f46917eec7664c9b2b5a3306da568aa4b6090de1b4e49563068a healthy

$ /bin/ls audit/1.1.0; du -sh archive
app-1.1.0.manifest
app-1.1.0.manifest.sig
app-1.1.0.sums
approvals
evidence.sums
index.txt
run.log
16K	archive

$ curl -s http://127.0.0.1:8087/
app 1.1.0 da39b35b93bd
```

Two tags, one archive, one line in the deployment ledger, sixteen kilobytes in `archive/`, and the front door serving the release that the archive proves. The `audit/1.1.0` directory is there because the restore unpacked it — that is the working copy of the evidence, not the evidence.

## What to carry out of this

The pipeline questions in this module were about making the right bytes and getting them to the right place. This one is about the only question anybody asks afterwards, which is *what happened*, and it has a dull answer: whatever you wrote down, in a place you chose, with a hash over it and a signature at the root.

Four rules survive this lab:

- **A run that is not recorded did not leave evidence.** Redirect the log, or accept that your account of a release is a memory.
- **Two layers of checksums, one signature.** The inner checksums travel with the files, the outer one identifies the file on disk, and the signature is the only thing a forger cannot rebuild — so put the signature over the record that names everything else.
- **Retention rules must know what is running.** Age is the wrong sole criterion in a world with rollbacks.
- **Restore is the test.** Delete the deployment, delete the state, and bring it back from the archive without building. If that does not work, the archive was a hope.

The maintenance side of the same instinct — checking that what you have is still intact before you need it — is [[maintenance-and-integrity]], and the workflow machinery this lab drives with `act` is [[github-actions]]. The capstone that follows takes a project through all of it at once: a repository, a pipeline, a review, a release, a failure, a recovery, and an audit at the end that reads nothing but what was written down.
```task
id: evi-the-evidence-of-a-release
title: The evidence of a release
goal: |
  `~/lab/delivery/keeping` holds the lab: a project in `work` whose tools build and release a tagged version, approve a digest, deploy what a signed manifest names, and pack, audit, prune and restore a release's evidence; a registry on `127.0.0.1:5000`; event files in `work/events`; and `1.0.0` released, approved, archived and serving on `127.0.0.1:8087`, with `v1.1.0` tagged and nothing done with it yet.

  Release `1.1.0` by running its tag event through the workflow, **keeping the run's log on disk** as `work/logs/release-1.1.0.log`, approve the digest for `prod`, and archive the release's evidence. Then write one file in the lab directory:

  - `audit.txt`: everything the audit of `1.1.0` printed, both streams.

  Nothing may be built twice, and the archive must hold the log of the run that actually made the release.
hints:
  - 'The job runs on the machine, so the run needs `-P self-hosted=-self-hosted` and the repository path in `REPO`.'
  - 'The event for the tag is already written; `act` takes it as `--eventpath events/tag-v1.1.0.json`.'
  - 'Nothing keeps a local run log for you. `> logs/release-1.1.0.log 2>&1` is the whole trick, and `archive.sh` refuses without it.'
  - '`approve.sh` takes a version and an environment.'
  - '`tar -tzf` lists what ended up in the archive without unpacking it.'
checks:
  - name: The run's log is on disk, and records a job that succeeded
    run: 'cd /home/learner/lab/delivery/keeping/work && grep -c "Job succeeded" logs/release-1.1.0.log'
    expect: "1"
  - name: The ledger indexes an archive for 1.1.0, with its hash and its size
    run: 'cd /home/learner/lab/delivery/keeping/work && grep -c "^1.1.0 [0-9a-f]\{64\} [0-9]\+$" archive/ledger.txt'
    expect: "1"
  - name: One line per version, however many times anything was archived
    run: 'cd /home/learner/lab/delivery/keeping/work && wc -l < archive/ledger.txt | tr -d " "'
    expect: "2"
  - name: The archive on disk is the archive that was written down
    run: 'cd /home/learner/lab/delivery/keeping/work && sha256sum -c archive/evidence-1.1.0.tar.gz.sha256 | grep -c ": OK$"'
    expect: "1"
  - name: It holds the manifest, the signature, the checksums, the index and the run log
    run: 'cd /home/learner/lab/delivery/keeping/work && tar -tzf archive/evidence-1.1.0.tar.gz | sed "s|^1.1.0/||" | grep -c -E "^(app-1.1.0.manifest|app-1.1.0.manifest.sig|app-1.1.0.sums|index.txt|evidence.sums|run.log)$"'
    expect: "6"
  - name: And the approval that names this release's digest
    run: 'cd /home/learner/lab/delivery/keeping/work && d=$(sed -n "s/^image //p" release/app-1.1.0.manifest) && tar -tzf archive/evidence-1.1.0.tar.gz | grep -c "^1.1.0/approvals/$d\.prod$"'
    expect: "1"
  - name: The log in the archive is the log of the run that made the release
    run: 'cd /home/learner/lab/delivery/keeping/work && a=$(tar -xzOf archive/evidence-1.1.0.tar.gz 1.1.0/run.log | sha256sum | cut -d" " -f1) && b=$(sha256sum < logs/release-1.1.0.log | cut -d" " -f1) && [ "$a" = "$b" ] && echo the-same'
    expect: "the-same"
  - name: Every file in the archive matches the checksums inside it
    run: 'cd /home/learner/lab/delivery/keeping && rm -rf chk && mkdir chk && tar -xzf work/archive/evidence-1.1.0.tar.gz -C chk && cd chk/1.1.0 && sha256sum -c evidence.sums | grep -c ": OK$"'
    expect: "6"
  - name: The audit you saved passed every gate
    run: 'cd /home/learner/lab/delivery/keeping && grep -c "^ok  " audit.txt'
    expect: "6"
  - name: And said so
    run: 'cd /home/learner/lab/delivery/keeping && grep -c "^audit: 1.1.0 is fully attested$" audit.txt'
    expect: "1"
  - name: 1.1.0 was built once
    run: 'cd /home/learner/lab/delivery/keeping/work && grep -c "^1.1.0 " state/releases.txt'
    expect: "1"
  - name: And the registry serves the digest the manifest names
    run: 'cd /home/learner/lab/delivery/keeping/work && d=$(sed -n "s/^image //p" release/app-1.1.0.manifest) && echo "$d" | grep -qE "^sha256:[0-9a-f]{64}$" && [ "$d" = "$(crane digest --insecure 127.0.0.1:5000/app:1.1.0)" ] && echo the-same'
    expect: "the-same"
setup: |
  EVID_DIR=/home/learner/lab/delivery/keeping
  @include shared/evidence-start.sh
solution: |
  D=/home/learner/lab/delivery/keeping
  cd $D/work
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > logs/release-1.1.0.log 2>&1
  sh tools/approve.sh 1.1.0 prod
  sh tools/archive.sh 1.1.0
  sh tools/audit.sh 1.1.0 > $D/audit.txt 2>&1
```
```task
id: evi-the-archive-that-checks-itself
title: The archive that checks itself
goal: |
  `~/lab/delivery/auditing` holds the same lab, with `1.0.0` released, approved, archived and serving on `127.0.0.1:8087`.

  Find out what the audit does about two different kinds of damage to that archive, and leave the lab with an archive that passes. Write three files in the lab directory, each holding both streams of one audit:

  - `good.txt`: the audit of the archive as it is now;
  - `changed.txt`: the audit after a single byte has been appended to the archive file;
  - `forged.txt`: the audit after the archive has been rebuilt with the commit in its manifest changed to forty zeros — and with the checksums inside it **and** the recorded hash of the archive recomputed, so that every hash in the system agrees.

  When you are done, `archive/evidence-1.0.0.tar.gz` must audit clean again and its manifest must name the real commit.
hints:
  - '`printf x >> archive/evidence-1.0.0.tar.gz` is enough damage for the first one.'
  - '`archive.sh` builds the bundle again from the workspace, which is how you undo either kind of damage.'
  - 'To rebuild a bundle by hand: unpack it somewhere, edit, then regenerate `evidence.sums` over every file except itself, `tar -czf` it back, and write a fresh `.sha256`.'
  - '`sha256sum` reads the file list from `find . -type f`, with the leading `./` stripped so the names stay relative.'
  - 'Read the audit output from the top: it tells you which gate it reached.'
checks:
  - name: The archive audited clean to begin with
    run: 'cd /home/learner/lab/delivery/auditing && grep -c "^audit: 1.0.0 is fully attested$" good.txt'
    expect: "1"
  - name: All six of its gates reported
    run: 'cd /home/learner/lab/delivery/auditing && grep -c "^ok  " good.txt'
    expect: "6"
  - name: One appended byte made the archive fail its own checksum
    run: 'cd /home/learner/lab/delivery/auditing && grep -c "^archive/evidence-1.0.0.tar.gz: FAILED$" changed.txt'
    expect: "1"
  - name: And the audit said which file it had stopped on
    run: 'cd /home/learner/lab/delivery/auditing && grep -c "^audit: archive/evidence-1.0.0.tar.gz is not the archive that was recorded$" changed.txt'
    expect: "1"
  - name: That audit never reached a single gate past the first
    run: 'cd /home/learner/lab/delivery/auditing && grep -q "is not the archive that was recorded$" changed.txt && grep -c "^ok  " changed.txt'
    expect: "0"
  - name: The forged archive satisfied both layers of checksums
    run: 'cd /home/learner/lab/delivery/auditing && grep -c -E "^(archive/evidence-1.0.0.tar.gz: OK|ok  6 files match the checksums inside the archive)$" forged.txt'
    expect: "2"
  - name: And was caught by the signature instead
    run: 'cd /home/learner/lab/delivery/auditing && grep -c "^audit: the manifest in the archive is not signed by anyone this project trusts$" forged.txt'
    expect: "1"
  - name: With nothing after that line
    run: 'cd /home/learner/lab/delivery/auditing && grep -q "not signed by anyone this project trusts$" forged.txt && grep -c -E "^(ok  the archived manifest|ok  the run log|ok  v1.0.0)" forged.txt'
    expect: "0"
  - name: The archive that is there now audits clean
    run: 'cd /home/learner/lab/delivery/auditing/work && grep -q "not signed by anyone this project trusts$" ../forged.txt && sh tools/audit.sh 1.0.0 | tail -n 1'
    expect: "audit: 1.0.0 is fully attested"
  - name: Its manifest names the commit the tag really points at
    run: 'cd /home/learner/lab/delivery/auditing/work && grep -q "not signed by anyone this project trusts$" ../forged.txt && a=$(tar -xzOf archive/evidence-1.0.0.tar.gz 1.0.0/app-1.0.0.manifest | sed -n "s/^commit //p") && [ "$a" = "$(git rev-parse v1.0.0^{commit})" ] && echo the-same'
    expect: "the-same"
  - name: The ledger still has one line for 1.0.0
    run: 'cd /home/learner/lab/delivery/auditing/work && grep -q "not signed by anyone this project trusts$" ../forged.txt && grep -c "^1.0.0 " archive/ledger.txt'
    expect: "1"
  - name: And the hash in it is the hash of the file on disk
    run: 'cd /home/learner/lab/delivery/auditing/work && grep -q "not signed by anyone this project trusts$" ../forged.txt && a=$(grep "^1.0.0 " archive/ledger.txt | cut -d" " -f2) && b=$(sha256sum archive/evidence-1.0.0.tar.gz | cut -d" " -f1) && [ "$a" = "$b" ] && echo the-same'
    expect: "the-same"
setup: |
  EVID_DIR=/home/learner/lab/delivery/auditing
  @include shared/evidence-start.sh
solution: |
  D=/home/learner/lab/delivery/auditing
  cd $D/work
  sh tools/audit.sh 1.0.0 > $D/good.txt 2>&1
  printf x >> archive/evidence-1.0.0.tar.gz
  sh tools/audit.sh 1.0.0 > $D/changed.txt 2>&1
  sh tools/archive.sh 1.0.0
  rm -rf $D/forge
  mkdir -p $D/forge
  tar -xzf archive/evidence-1.0.0.tar.gz -C $D/forge
  cd $D/forge/1.0.0
  sed -i 's/^commit .*/commit 0000000000000000000000000000000000000000/' app-1.0.0.manifest
  find . -type f ! -name evidence.sums | sed 's|^\./||' | sort | xargs sha256sum > evidence.sums
  cd $D/work
  tar -czf archive/evidence-1.0.0.tar.gz -C $D/forge 1.0.0
  sha256sum archive/evidence-1.0.0.tar.gz > archive/evidence-1.0.0.tar.gz.sha256
  sh tools/audit.sh 1.0.0 > $D/forged.txt 2>&1
  sh tools/archive.sh 1.0.0
```
```task
id: evi-the-retention-that-knows-what-is-running
title: The retention that knows what is running
goal: |
  `~/lab/delivery/pruning` holds the same lab with both releases archived — `1.0.0` and `1.1.0` — and `1.0.0` is the one serving on `127.0.0.1:8087`, because somebody rolled back to it.

  Retention here is one archive. Get there, without losing the evidence for anything that is in front, and write three files in the lab directory:

  - `refused.txt`: both streams of the pruning attempt that the rule stops;
  - `pruned.txt`: both streams of the pruning that goes through;
  - `gone.txt`: both streams of an audit of `1.0.0` afterwards.

  At the end `1.1.0` must be what is deployed and the only release with an archive.
hints:
  - '`prune.sh` takes the number of archives to keep.'
  - 'Read the refusal: it names a version and says why that version is different from the others.'
  - 'The rule reads the last healthy line of `state/deployed.txt`, so the way past it is a deployment, not an edit.'
  - '`deploy.sh` takes a version and needs nothing but its manifest.'
  - 'An audit of a release whose archive is gone is not a failure; find out what it is.'
checks:
  - name: The rule refused, and named the release it was protecting
    run: 'cd /home/learner/lab/delivery/pruning && grep -c "^prune: 1.0.0 is what is deployed; its evidence is not expendable$" refused.txt'
    expect: "1"
  - name: That attempt removed nothing
    run: 'cd /home/learner/lab/delivery/pruning && grep -q "its evidence is not expendable$" refused.txt && grep -c "^removed the evidence" refused.txt'
    expect: "0"
  - name: The pruning that went through removed 1.0.0's evidence
    run: 'cd /home/learner/lab/delivery/pruning && grep -c "^removed the evidence for 1.0.0$" pruned.txt'
    expect: "1"
  - name: And reported what it kept
    run: 'cd /home/learner/lab/delivery/pruning && grep -c "^prune: kept 1.1.0$" pruned.txt'
    expect: "1"
  - name: The ledger is one line, for 1.1.0
    run: 'cd /home/learner/lab/delivery/pruning/work && [ "$(wc -l < archive/ledger.txt | tr -d " ")" = "1" ] && grep -c "^1.1.0 [0-9a-f]\{64\} [0-9]\+$" archive/ledger.txt'
    expect: "1"
  - name: Nothing of 1.0.0's archive is left in the directory
    run: 'cd /home/learner/lab/delivery/pruning/work && /bin/ls archive | grep -c "1\.0\.0"'
    expect: "0"
  - name: An audit of 1.0.0 now says there is nothing to audit
    run: 'cd /home/learner/lab/delivery/pruning && grep -c "^audit: there is no archive for 1.0.0$" gone.txt'
    expect: "1"
  - name: While 1.1.0 still audits clean
    run: 'cd /home/learner/lab/delivery/pruning/work && grep -q "there is no archive for 1.0.0$" ../gone.txt && sh tools/audit.sh 1.1.0 | tail -n 1'
    expect: "audit: 1.1.0 is fully attested"
  - name: The front door is serving 1.1.0
    run: 'cd /home/learner/lab/delivery/pruning && curl -s http://127.0.0.1:8087/ | grep -c "^app 1.1.0 "'
    expect: "1"
  - name: And the deployment ledger's last healthy release is the one with the archive
    run: 'cd /home/learner/lab/delivery/pruning/work && grep " healthy$" state/deployed.txt | tail -n 1 | cut -d" " -f1'
    expect: "1.1.0"
setup: |
  EVID_DIR=/home/learner/lab/delivery/pruning
  @include shared/evidence-start.sh
  cd /home/learner/lab/delivery/pruning/work
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > logs/release-1.1.0.log 2>&1
  sh tools/approve.sh 1.1.0 prod > /dev/null
  sh tools/archive.sh 1.1.0 > /dev/null
  sh tools/deploy.sh 1.0.0 > /dev/null
solution: |
  D=/home/learner/lab/delivery/pruning
  cd $D/work
  sh tools/prune.sh 1 > $D/refused.txt 2>&1
  sh tools/deploy.sh 1.1.0
  sh tools/prune.sh 1 > $D/pruned.txt 2>&1
  sh tools/audit.sh 1.0.0 > $D/gone.txt 2>&1
```
```task
id: evi-the-restore-drill
title: The restore drill
goal: |
  `~/lab/delivery/restoring-evidence` holds the same lab after a disaster. `1.1.0` was released, approved and archived, and then the deployment was destroyed: the container is gone, and `release/`, `state/`, `dist/` and `audit/` with them. What is left is the repository, the tools, the approvals, the logs and `archive/`.

  Bring `1.1.0` back, and prove that what came back is what went out. Write two files in the lab directory:

  - `lost.txt`: both streams of a request to `http://127.0.0.1:8087/` while nothing is answering;
  - `restored.txt`: both streams of the restore.

  Then regenerate the one artifact the archive deliberately did not keep, so that the restored checksum file verifies. Nothing may be rebuilt: no image, no push, no new release record.
hints:
  - '`curl -sS -m 2 http://127.0.0.1:8087/` writes its failure to the error stream, so redirect both.'
  - '`restore.sh` takes a version and does the rest, starting with an audit it refuses to skip.'
  - 'The restored `release/app-1.1.0.sums` names a file under `dist/`, which the archive never held.'
  - '`git archive --format=tar.gz --prefix="app-1.1.0/"` on the tag''s commit makes that file again, byte for byte.'
  - 'A rebuild would write a new line into `state/releases.txt`; a restore has no reason to.'
checks:
  - name: The front door was answering nothing when you looked
    run: 'cd /home/learner/lab/delivery/restoring-evidence && grep -c "Failed to connect to 127.0.0.1 port 8087" lost.txt'
    expect: "1"
  - name: The restore put the evidence back first
    run: 'cd /home/learner/lab/delivery/restoring-evidence && grep -c "^restored the evidence for 1.1.0: manifest, signature and checksums$" restored.txt'
    expect: "1"
  - name: Then the deployment
    run: 'cd /home/learner/lab/delivery/restoring-evidence && grep -c "^deployed 1.1.0: app 1.1.0 [0-9a-f]\{12\}$" restored.txt'
    expect: "1"
  - name: And said where it had come from
    run: 'cd /home/learner/lab/delivery/restoring-evidence && grep -c "^restore: 1.1.0 is serving again, out of its archive and the registry$" restored.txt'
    expect: "1"
  - name: The manifest in release is byte for byte the one in the archive
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && tar -xzOf archive/evidence-1.1.0.tar.gz 1.1.0/app-1.1.0.manifest | diff - release/app-1.1.0.manifest > /dev/null && echo the-same'
    expect: "the-same"
  - name: And so is its signature
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && tar -xzOf archive/evidence-1.1.0.tar.gz 1.1.0/app-1.1.0.manifest.sig | diff - release/app-1.1.0.manifest.sig > /dev/null && echo the-same'
    expect: "the-same"
  - name: The recorded digest was written from the manifest
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && d=$(cat state/digest-1.1.0.txt) && echo "$d" | grep -qE "^sha256:[0-9a-f]{64}$" && [ "$d" = "$(sed -n "s/^image //p" release/app-1.1.0.manifest)" ] && echo the-same'
    expect: "the-same"
  - name: Nothing was built, so there is no release record to show
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && [ -f state/digest-1.1.0.txt ] && /bin/ls state | grep -c "^releases.txt$"'
    expect: "0"
  - name: What is running is that digest, not a tag
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && d=$(cat state/digest-1.1.0.txt) && docker inspect --format "{{.Config.Image}}" app-kept | grep -c "@$d$"'
    expect: "1"
  - name: The front door serves 1.1.0 again
    run: 'cd /home/learner/lab/delivery/restoring-evidence && curl -s http://127.0.0.1:8087/ | grep -c "^app 1.1.0 "'
    expect: "1"
  - name: The regenerated tarball matches the checksum file that came out of the archive
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && sha256sum -c release/app-1.1.0.sums | grep -c ": OK$"'
    expect: "1"
  - name: And it is what the tag produces
    run: 'cd /home/learner/lab/delivery/restoring-evidence/work && a=$(git archive --format=tar.gz --prefix="app-1.1.0/" v1.1.0 | sha256sum | cut -d" " -f1) && [ "$a" = "$(cut -d" " -f1 release/app-1.1.0.sums)" ] && echo the-same'
    expect: "the-same"
setup: |
  EVID_DIR=/home/learner/lab/delivery/restoring-evidence
  @include shared/evidence-start.sh
  cd /home/learner/lab/delivery/restoring-evidence/work
  act push --eventpath events/tag-v1.1.0.json -P self-hosted=-self-hosted --env REPO="$PWD" > logs/release-1.1.0.log 2>&1
  sh tools/approve.sh 1.1.0 prod > /dev/null
  sh tools/archive.sh 1.1.0 > /dev/null
  docker rm -f app-kept > /dev/null
  rm -rf release state dist audit
solution: |
  D=/home/learner/lab/delivery/restoring-evidence
  cd $D/work
  curl -sS -m 2 http://127.0.0.1:8087/ > $D/lost.txt 2>&1
  sh tools/restore.sh 1.1.0 > $D/restored.txt 2>&1
  mkdir -p dist
  git archive --format=tar.gz --prefix="app-1.1.0/" "$(git rev-parse v1.1.0^{commit})" > dist/app-1.1.0.tar.gz
  sha256sum -c release/app-1.1.0.sums
```
```quiz
id: evi-why-a-signature-at-the-root
question: "The forged bundle was unpacked, its manifest edited, its inner `evidence.sums` recomputed over the modified files, re-packed, and its outer `.sha256` rewritten. The audit then printed `archive/evidence-1.0.0.tar.gz: OK` and `ok  6 files match the checksums inside the archive` before refusing at the next gate. What does that sequence establish about the two layers of checksums?"
options:
  - id: a
    text: "That checksums only prove nothing has changed since somebody wrote the hash down, so a whole chain of them can be rebuilt by anyone who can rewrite every link — which is why one signature over the record is what makes the rest of the chain worth anything"
    correct: true
  - id: b
    text: "That the inner checksum file is redundant, since the outer hash already covers every byte of the archive and a second layer adds nothing but work"
  - id: c
    text: "That SHA-256 was broken by the forgery, so the bundle should use a stronger hash and then the two layers would be enough on their own"
  - id: d
    text: "That the audit's gate order is wrong: the signature should be checked first, and then neither checksum layer would have reported `OK` on a forged file"
explanation: |
  A hash answers one question — *are these the bytes whose hash this is* — and it answers it to anyone holding the hash. It says nothing about who produced the hash, so a forger who can write files can write the hashes of the files they wrote, and every comparison will agree. That is exactly what happened: both layers reported clean on a bundle whose manifest had been changed. The signature is a different kind of statement, because producing it requires the key, and the key is the one thing the forger did not have. Put the signature over the record that names everything else and a single unforgeable fact anchors the whole bundle. Answer **b** mistakes the two layers for duplicates; they answer different questions — the inner one travels with the files after the archive is unpacked and re-packed, and the outer one identifies the file sitting on a backup drive — and the lesson's own two failures, a flipped byte and a missing file, were each caught by only one of them. Answer **c** blames the hash function: nothing about SHA-256 failed here, the forger simply recomputed it honestly. Answer **d** changes the order to hide the result; checking the signature first would still leave a bundle whose checksums anyone can regenerate, and it would mean reading files out of an archive before establishing that the archive is the one that was recorded.
```
```quiz
id: evi-what-the-unsigned-approval-means
question: "The same forgery applied to the approval record instead of the manifest — `approved-by` changed to `nobody@yard.example`, checksums recomputed, outer hash rewritten — produced `ok  nobody@yard.example approves 1.1.0` and then `audit: 1.1.0 is fully attested`. What is the right reading of that result?"
options:
  - id: a
    text: "The audit is working as designed and the design has a stated limit: only the manifest is signed, so only the manifest is protected, and the approval is a copy whose authority comes from wherever it was written — which is why the fixes are to sign approvals, to name them in the signed manifest, or to keep the platform's own audit log"
    correct: true
  - id: b
    text: "The audit has a bug: it should compare the approval against the copy in `approvals/` in the workspace, which would have caught the forgery immediately"
  - id: c
    text: "Approvals should not be archived at all, since an unsigned file in a bundle is worse than nothing and invites exactly this kind of confidence"
  - id: d
    text: "The forgery was detected, because the audit printed the forged name — reporting the changed value is what catching it means"
explanation: |
  Nothing malfunctioned. The bundle's integrity was verified, the manifest's signature was verified, and an approval naming the right digest was found — all true statements, none of which was ever a statement about who really approved. Saying so plainly is the point: a verification tool's value depends on knowing precisely which claims it covers, and a tool that implies more than it checks is worse than one that checks less and says so. The three repairs are all real practice. Signing the approval with the approver's key and verifying it against an allowed-signers list per environment is the direct fix. Naming the approval digests inside the signed manifest pulls them under the existing signature, which is what an in-toto layout or an SLSA attestation does with one signed statement that enumerates the rest. And on a hosted runner the original approval is an entry in an audit log the approver authenticated into, where the file in your bundle is only a convenient copy. Answer **b** proposes comparing the archive against the workspace, which inverts the purpose of an archive — the workspace is the thing that will not be there. Answer **c** throws away a useful copy; the mistake is not keeping it but mistaking it for proof. Answer **d** confuses reporting a value with verifying it.
```
```quiz
id: evi-why-retention-asks-what-is-deployed
question: "`prune.sh 1` refused with `prune: 1.0.0 is what is deployed; its evidence is not expendable`, and the version it was protecting was the *oldest* archive in the ledger. The refusal happens in a loop that runs before anything is deleted. Why is that rule worth the extra code, and why that ordering?"
options:
  - id: a
    text: "Because a rollback makes the oldest release the one in production and so the one you will be asked about, which an age-based rule gets exactly backwards — and because a check that runs before the deletions means a refusal leaves every archive intact, which is what makes the tool safe to run unattended"
    correct: true
  - id: b
    text: "Because deleting the archive of a running release would stop the container, so the check protects the deployment rather than the evidence"
  - id: c
    text: "Because the newest archive is always the one that matters and the rule is a safety net for the rare case where the ledger is out of order"
  - id: d
    text: "Because the ledger must never shrink while a deployment exists, so retention can only run when nothing is deployed"
explanation: |
  Retention rules are written in terms of age because age is easy to compute, and rollbacks are precisely the event that breaks the assumption behind it. A six-month-old release that was put back in front last night is the single release an incident review will ask about, and an age-based timer that ran before the question arrived is the reason nobody can answer it. Asking the deployment ledger what is actually running costs five lines and removes that whole class of accident. The ordering matters for a different reason: a tool that deletes two archives and then refuses on the third has already done damage, and nobody can trust it on a timer. Checking every candidate first and only then deleting means the refusal is total, and the operator finds the system exactly as they left it. Answer **b** invents a dependency — the container runs from the registry and does not read the archive at all, which is why `audit` reports the pruned release as missing while the deployment carries on. Answer **d** turns a narrow exception into a prohibition; retention has to work in a system that always has something deployed. Answer **c** has it upside down: the rule exists for the ordinary case, not a rare one, and the ledger's order was correct throughout.
```
```quiz
id: evi-what-the-archive-leaves-out
question: "After the restore, `sha256sum -c release/app-1.1.0.sums` reported `dist/app-1.1.0.tar.gz: FAILED open or read`, and `git archive --format=tar.gz --prefix=app-1.1.0/` on the tag's commit produced a file that then verified `OK`. The archive had never held that tarball. Was leaving it out defensible, and what does the result turn on?"
options:
  - id: a
    text: "Yes: the bundle keeps what nothing else can regenerate — the run's log, the approval, the signature — and leaves out an artifact that a backed-up repository reproduces byte for byte from its tag; if an artifact cannot be regenerated that way, it belongs in the bundle"
    correct: true
  - id: b
    text: "No: a release archive that cannot produce the release's own artifact is incomplete, and the regeneration only worked because this project's tarball happens to be small"
  - id: c
    text: "Yes, because the checksum file is the real evidence and the artifact it describes never needs to exist again once a release has been deployed"
  - id: d
    text: "No: the `FAILED open or read` line shows the restore was incomplete, and a correct restore would have rebuilt both the tarball and the image from source"
explanation: |
  The division of labour is the whole answer. The registry holds the image. The repository holds the source, the tag, and through `git archive` anything derived from them — the regenerated tarball hashed to the same value the release was signed against, from the tag object or the commit alike, because a commit's content is fixed. What nothing else holds is the log of a run that happened once, the approval somebody gave once, and the signature over the record of both, and that is exactly what the bundle keeps, in about a kilobyte and a half. The condition is worth remembering as a rule: if you cannot regenerate your artifact from a tag — a compiled binary, a container image, anything a toolchain's version leaks into — then it belongs in the bundle too, and the bundle stops being small. Answer **b** generalises from size when the real property is reproducibility. Answer **c** goes too far in the other direction: the artifact is the thing users receive, and the checksum file exists to say something about it, not to replace it. Answer **d** asks a restore to rebuild, which is the one thing a restore must not do — a rebuild produces bytes nobody approved, wearing an old version number, and the whole point of restoring from a digest in a signed manifest is that it is provably the artifact that worked.
```
