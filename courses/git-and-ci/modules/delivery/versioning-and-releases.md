---
id: versioning-and-releases
title: "Versioning and releases"
summary: "A version number is a promise about compatibility, and a release is the moment it is made. This lesson derives the next version from the commits since the last tag, writes the changelog section from the same commits, puts those notes inside a signed tag, and then runs the release pipeline from a tag push event — taking the version from the ref and the commit from the tag object. It ends with the refusals that matter: a version already released, a dirty tree, a tag that does not exist, and a signature whose key nobody vouches for."
minutes: 120
objectives:
  - "Decide the next version from the commits since the last tag rather than by hand, and say what each part of a SemVer number promises"
  - "Read `git describe` as a distance from the last release, with `--abbrev=0`, `--long` and `--dirty`"
  - "Write a changelog section from `git log` and keep it in the repository alongside the code"
  - "Put the release notes inside the tag object, and keep markdown headings there with `--cleanup=verbatim`"
  - "Sign a release tag with `git tag -s` and check it with `git tag -v`"
  - "Refuse a release that is already tagged, malformed, or built from an uncommitted tree"
  - "Drive a release from a tag push event with `act push --eventpath`, taking the version from `GITHUB_REF` and the commit from the tag object"
  - "Write release metadata in ids that cannot drift, and sort tags by version instead of by name"
sources:
  - title: "git tag"
    url: https://git-scm.com/docs/git-tag
  - title: "git describe"
    url: https://git-scm.com/docs/git-describe
  - title: "Semantic Versioning 2.0.0"
    url: https://semver.org/
  - title: "Conventional Commits 1.0.0"
    url: https://www.conventionalcommits.org/en/v1.0.0/
resources:
  - title: "GitHub Actions: triggering on tags"
    url: https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/events-that-trigger-workflows#push
    kind: docs
    note: "The `tags` filter on a push trigger, and what the event carries for a tag."
  - title: "Keep a Changelog"
    url: https://keepachangelog.com/en/1.1.0/
    kind: docs
    note: "The section headings this lesson's changelog uses, and why a changelog is written for people."
  - title: "git-config(1), tag.sort"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-tagsort
    kind: reference
    note: "Making `version:refname` the default order so `v1.10.0` never sorts before `v1.9.0` again."
---

A version number is not a label. It is a promise, and the promise has three parts: a major number that changes when something that used to work stops working, a minor number that changes when something is added and everything old still works, and a patch number that changes when something is fixed and nothing is added. Semantic Versioning writes that down formally. The hard part is not the rule. The hard part is that the rule is about *what happened in the code*, and the person typing the number is usually guessing.

So don't guess. The commits since the last release are a record of what happened, and if they are written in a form a program can read, the version follows from them. The previous lesson built an artifact that was a function of a commit. This lesson makes the version a function of the commits, the changelog a function of the same commits, and the release a function of a tag.

```console runnable
$ git log --oneline
387138e chore: the tools a release uses
8bb9ea7 chore: ignore what the pipeline writes
a46d19a feat: a json command for the version
6c8cc4d docs: say what count counts
09a43f0 fix: count prints zero records for empty input
36a393e release: 1.0.0
0357c25 docs: a README
a2f317d feat: a run command with version and count

$ git tag -l
v1.0.0

$ cat CHANGELOG.md
# Changelog

## 1.0.0 - 2026-09-11

### Added

- a run command with version and count (first release)

$ find . -type f -not -path "./.git/*" | sort
./.github/workflows/tag.yml
./.gitignore
./CHANGELOG.md
./README.md
./src/run.sh
./tools/changelog.sh
./tools/event.sh
./tools/meta.sh
./tools/release.sh
./tools/version.sh

$ cat .github/workflows/tag.yml
name: tag release
on:
  push:
    tags: ["v*"]
jobs:
  release:
    runs-on: self-hosted
    steps:
      - name: what arrived
        run: |
          cd "$REPO"
          echo "event $GITHUB_EVENT_NAME ref $GITHUB_REF type $GITHUB_REF_TYPE"
          echo "sha $GITHUB_SHA is a $(git cat-file -t "$GITHUB_SHA")"
      - name: the version is the tag, and nothing else
        run: |
          cd "$REPO"
          v="${GITHUB_REF#refs/tags/v}"
          sh tools/meta.sh "$v"
```

Eight commits, a `v1.0.0` tag five commits back, a `CHANGELOG.md` with one section in it, and five tools. The commit subjects are the thing to notice: `feat:`, `fix:`, `docs:`, `chore:`, `release:`. That is the Conventional Commits style — a type, an optional scope in parentheses, an optional `!` for a breaking change, a colon, a space, and a summary. Git knows nothing about it; it is a convention about the first line of a message, and its whole value is that it makes the history machine-readable without anyone writing a second record by hand.

The workflow is triggered by tags only — `on: push: tags: ["v*"]` — and its job reads `GITHUB_REF`, which is where this lesson ends up.

```console runnable
$ ls -l ../keys
total 12
-rw-r--r-- 1 learner learner 115 Oct 21 14:49 allowed_signers
-rw------- 1 learner learner 411 Oct 21 14:49 signing
-rw-r--r-- 1 learner learner  98 Oct 21 14:49 signing.pub

$ ssh-keygen -l -f ../keys/signing.pub
256 SHA256:qDrxOceD6OqfBFwzsfod7hFM+mFnWYKbjnu4QSgYh64 day@yard.example (ED25519)

$ cut -d" " -f1 ../keys/allowed_signers
day@yard.example

$ git config get gpg.format; git config get user.signingKey; git config get gpg.ssh.allowedSignersFile
ssh
/home/learner/lab/delivery/versioning/keys/signing.pub
/home/learner/lab/delivery/versioning/keys/allowed_signers
```

The lab has its own signing key: an ed25519 key made by `ssh-keygen` inside the lab folder, an `allowed_signers` file naming the one identity it belongs to, and three settings that tell Git to use it — `gpg.format ssh`, `user.signingKey` pointing at the **public** half, and `gpg.ssh.allowedSignersFile` for verification. `ls -l` shows the private half as `-rw-------`, readable only by its owner, and we never print it: the only thing worth looking at is its fingerprint, `SHA256:qDrxOceD6Oqf…`, which is what `git tag -v` will name later.

This is the arrangement [[signing-and-releases]] builds from nothing; here it is already in place, the way a release machine would have it, so the lesson can spend its attention on the release.

## Where are we?

```console runnable
$ git describe --tags
v1.0.0-5-g387138e

$ git describe --tags --long
v1.0.0-5-g387138e

$ git describe --tags --abbrev=0 --match "v[0-9]*"
v1.0.0

$ printf "x\n" >> README.md; git describe --tags --dirty
v1.0.0-5-g387138e-dirty

$ git checkout -- README.md; git describe --tags --dirty
v1.0.0-5-g387138e
```

`git describe` answers "where am I, in terms of the last tag", and the answer has three fields joined by dashes. `v1.0.0-5-g387138e` means: the nearest tag reachable from here is `v1.0.0`, there are **5** commits between it and here, and the commit we are on abbreviates to `387138e` — the `g` stands for git and is there so the string can be told apart from a plain tag name. On a commit that *is* tagged, `describe` prints just the tag, which is why `--long` exists: it forces the three-field form so a script never has to handle two shapes. Here we are five commits out, so both forms agree.

`--abbrev=0` throws the distance and the hash away and leaves the tag name — the one-line way to ask "what was the last release?", which is exactly what the version tool needs. `--match "v[0-9]*"` keeps it from being confused by tags that are not releases.

`--dirty` appends `-dirty` when the working tree differs from the commit. It is cheap insurance for anything that stamps a version into a binary: a build whose version says `-dirty` is a build nobody else can reproduce, and the string says so out loud. [[signing-and-releases]] covers `describe` as release identity in more detail.

```console runnable
$ git rev-list --count --no-merges v1.0.0..HEAD
5

$ git log --no-merges --format="%h %s" v1.0.0..HEAD
387138e chore: the tools a release uses
8bb9ea7 chore: ignore what the pipeline writes
a46d19a feat: a json command for the version
6c8cc4d docs: say what count counts
09a43f0 fix: count prints zero records for empty input

$ git shortlog -s -n v1.0.0..HEAD
     5	Day Baker
```

Five commits since the tag, and the subjects say what kind of five they are: one `fix`, one `docs`, one `feat`, two `chore`. `git shortlog -s -n` groups the same range by author with counts — the other question a release asks, and in a lab with one author a short answer.

## The version follows from the commits

```console runnable
$ cat tools/version.sh
#!/bin/sh
# version.sh — the next version, decided by the commits since the last release
set -e
last=$(git describe --tags --abbrev=0 --match "v[0-9]*" 2> /dev/null) || last=
if [ -z "$last" ]; then
	echo "1.0.0 no release yet"
	exit 0
fi
cur=${last#v}
maj=${cur%%.*}
rest=${cur#*.}
min=${rest%%.*}
pat=${rest##*.}
n=$(git rev-list --count --no-merges "$last..HEAD")
if [ "$n" -eq 0 ]; then
	echo "version: nothing has been committed since $last" >&2
	exit 1
fi
breaks=$(git log --no-merges -E --grep="^BREAKING CHANGE:" --grep="^[a-z]+(\([^)]*\))?!:" --format="%H" "$last..HEAD" | wc -l)
feats=$(git log --no-merges --format="%s" "$last..HEAD" | grep -c -E "^feat(\([^)]*\))?:" || true)
fixes=$(git log --no-merges --format="%s" "$last..HEAD" | grep -c -E "^fix(\([^)]*\))?:" || true)
if [ "$breaks" -gt 0 ]; then
	printf '%s.0.0 %s breaking since %s\n' "$((maj + 1))" "$breaks" "$last"
elif [ "$feats" -gt 0 ]; then
	printf '%s.%s.0 %s added since %s\n' "$maj" "$((min + 1))" "$feats" "$last"
else
	printf '%s.%s.%s %s fixed of %s commits since %s\n' "$maj" "$min" "$((pat + 1))" "$fixes" "$n" "$last"
fi
```

Twenty-nine lines, and the arithmetic is the least interesting part of it.

`last=$(git describe --tags --abbrev=0 --match "v[0-9]*")` finds the previous release, and the `|| last=` arranges that a repository with no tags at all gets the answer `1.0.0 no release yet` rather than an error. Then the three numbers come out of the tag name with ordinary shell parameter expansion: `${last#v}` drops the `v`, `${cur%%.*}` keeps everything before the first dot, `${rest#*.}` drops everything up to the first dot, and `${rest##*.}` keeps everything after the last one. No `cut`, no `sed`, no subprocesses.

The counts are the decision. `--grep` searches the whole commit message, so the breaking count asks for commits whose message has a line beginning `BREAKING CHANGE:` *or* a subject with a `!` before the colon — two patterns, and `git log` treats repeated `--grep` as "any of these", so a commit matching both is still one commit. The feature and fix counts look only at subjects, one line per commit, so counting lines is counting commits.

Then the ladder: any breaking change makes it a major release, otherwise any feature makes it a minor one, otherwise it is a patch. That ordering is SemVer's, and it matters that it is a ladder rather than a sum — a release with one breaking change and nine features is a major release, not both.

```console runnable
$ sh tools/version.sh
1.1.0 1 added since v1.0.0

$ git log --no-merges -E --grep "^feat(\([^)]*\))?:" --format="%h %s" v1.0.0..HEAD
a46d19a feat: a json command for the version
```

`1.1.0 1 added since v1.0.0`: one feature in the range, no breaking changes, so the minor number goes up and the patch number goes back to zero. The second command is the tool's own question asked by hand, and it names the commit responsible — `a46d19a feat: a json command for the version`. A version number you can trace to a commit is a version number you can defend in a meeting.

## The changelog comes from the same place

```console runnable
$ cat tools/changelog.sh
#!/bin/sh
# changelog.sh — the section for one version, written from the commits it contains
set -e
v=${1:?changelog.sh needs a version}
last=$(git describe --tags --abbrev=0 --match "v[0-9]*" 2> /dev/null) || last=
range=HEAD
[ -n "$last" ] && range="$last..HEAD"
d=$(git log -1 --date=short --format=%cd HEAD)

group() {
	git log --no-merges --reverse --format="%s (%h)" "$range" | sed -n "s/^$1//p" | sed 's/^/- /'
}

{
	printf '## %s - %s\n' "$v" "$d"
	b=$(group "[a-z]*!: ")
	a=$(group "feat[^:!]*: ")
	f=$(group "fix[^:!]*: ")
	c=$(group "perf[^:!]*: ")
	[ -n "$b" ] && printf '\n### Breaking\n\n%s\n' "$b"
	[ -n "$a" ] && printf '\n### Added\n\n%s\n' "$a"
	[ -n "$f" ] && printf '\n### Fixed\n\n%s\n' "$f"
	[ -n "$c" ] && printf '\n### Changed\n\n%s\n' "$c"
	printf '\n'
} > .git/release-notes.txt

{
	head -n 1 CHANGELOG.md
	printf '\n'
	cat .git/release-notes.txt
	tail -n +3 CHANGELOG.md
} > CHANGELOG.new
mv CHANGELOG.new CHANGELOG.md
cat .git/release-notes.txt
```

The `group` function is the whole file. `git log --no-merges --reverse --format="%s (%h)"` prints one line per commit, oldest first, as a subject followed by its abbreviated hash in parentheses. `sed -n "s/^$1//p"` keeps only the lines whose subject starts with the pattern it was given — and *strips that prefix*, so `feat: a json command for the version (a46d19a)` becomes `a json command for the version (a46d19a)`. The second `sed` turns it into a markdown bullet.

The patterns are worth reading closely. `feat[^:!]*: ` matches `feat: ` and `feat(cli): ` and stops at a `!`, so a breaking feature is *not* counted as an ordinary addition; `[a-z]*!: ` is the one that catches it, and its section comes first because a reader scanning a changelog needs the breaking news at the top.

The date is the released commit's own date, not today's — `git log -1 --date=short --format=%cd` — so running the tool twice on the same history gives the same section. The notes are written to `.git/release-notes.txt` as well as prepended to `CHANGELOG.md`, because the tag is about to want them.

```console runnable
$ sh tools/changelog.sh 1.1.0
## 1.1.0 - 2026-09-17

### Added

- a json command for the version (a46d19a)

### Fixed

- count prints zero records for empty input (09a43f0)


$ head -n 14 CHANGELOG.md
# Changelog

## 1.1.0 - 2026-09-17

### Added

- a json command for the version (a46d19a)

### Fixed

- count prints zero records for empty input (09a43f0)

## 1.0.0 - 2026-09-11


$ git checkout -- CHANGELOG.md; git status --short
```

`## 1.1.0 - 2026-09-17`, an `### Added` bullet and a `### Fixed` bullet, each ending in the hash of the commit it came from. Prepending puts the new section directly under the `# Changelog` title and leaves `1.0.0` below it, which is the order a changelog is read in: newest first. The two `chore` commits and the `docs` commit are not in it, and that is a decision, not an oversight — a changelog is for the people who use the software, and they do not care that the tools directory was tidied.

`git checkout -- CHANGELOG.md` puts it back, because the next tool is going to do this properly.

## The notes belong in the tag

A changelog in the repository is for people reading the repository. The tag is what a pipeline sees, so the notes go there too.

```console runnable
$ git tag -a notes-test -F .git/release-notes.txt

$ git tag -n99 -l notes-test
notes-test      - a json command for the version (a46d19a)
    
    - count prints zero records for empty input (09a43f0)

$ git tag -a notes-kept --cleanup=verbatim -F .git/release-notes.txt

$ git tag -n99 -l notes-kept
notes-kept      ## 1.1.0 - 2026-09-17
    
    ### Added
    
    - a json command for the version (a46d19a)
    
    ### Fixed
    
    - count prints zero records for empty input (09a43f0)
    

$ git tag -d notes-test notes-kept
Deleted tag 'notes-test' (was fc57d2c)
Deleted tag 'notes-kept' (was c511fe7)
```

And here is a trap worth meeting once, deliberately. `git tag -a notes-test -F .git/release-notes.txt` reads the message from the file, and the tag it makes has *lost every markdown heading*: no `## 1.1.0`, no `### Added`, just the two bullets. Git's default cleanup for a tag message strips lines beginning with `#`, because in an editor those are the instruction lines Git itself put there. Handed a markdown file, that rule quietly eats the structure.

`--cleanup=verbatim` turns it off, and `notes-kept` holds the section exactly as written, headings and all. `git tag -n99 -l` is how to read a tag message back — `-n<N>` prints up to N lines of it, and 99 is the conventional way of saying "all of it".

```console runnable
$ cat tools/release.sh
#!/bin/sh
# release.sh — the changelog, the commit that carries it, and a signed tag on top
set -e
v=${1:?release.sh needs a version}
case $v in
[0-9]*.[0-9]*.[0-9]*) ;;
*)
	echo "release: $v is not a version of three numbers" >&2
	exit 1
	;;
esac
if git rev-parse --verify --quiet "refs/tags/v$v" > /dev/null; then
	echo "release: v$v is already a tag; a released version is never rebuilt" >&2
	exit 1
fi
git diff --quiet HEAD || {
	echo "release: the tree has uncommitted changes; refusing to release it" >&2
	exit 1
}
sh tools/changelog.sh "$v" > /dev/null
git add CHANGELOG.md
git commit -q -m "release: $v"
git tag -s "v$v" --cleanup=verbatim -F .git/release-notes.txt
printf 'release: v%s on %s\n' "$v" "$(git rev-parse --short=12 HEAD)"
git tag -v "v$v" 2>&1 | sed -n 's/^Good/signature: Good/p'
```

`release.sh` is four refusals and five actions.

The refusals come first and in order of cheapness: the version has to look like three numbers, which `case` checks without spawning anything; `refs/tags/v$v` must not already exist, because a released version is a promise about a particular set of bytes and reissuing it breaks that promise; and `git diff --quiet HEAD` must be silent, because a release built from a tree nobody committed is not a release, as the previous lesson showed at length.

Then: write the changelog section, commit it with the subject `release: $v`, and tag that commit with `git tag -s --cleanup=verbatim -F .git/release-notes.txt`. The order matters. The changelog commit is part of the release, so the tag has to come after it — which means the tag names a commit that contains the notes describing it, and the notes live in the tag as well. Finally the script verifies its own signature and prints the one line of `git tag -v` that matters.

```console runnable
$ sh tools/release.sh 1.1.0
release: v1.1.0 on bcaf329ccfc1
signature: Good "git" signature for day@yard.example with ED25519 key SHA256:qDrxOceD6OqfBFwzsfod7hFM+mFnWYKbjnu4QSgYh64

$ git log --oneline -n 2
bcaf329 release: 1.1.0
387138e chore: the tools a release uses

$ git cat-file -p v1.1.0 | sed -n "1,12p"
object bcaf329ccfc1beb63154756cdd6b17de5e400abd
type commit
tag v1.1.0
tagger Day Baker <day@yard.example> 1792594154 +0000

## 1.1.0 - 2026-09-17

### Added

- a json command for the version (a46d19a)

### Fixed

$ git tag -v v1.1.0 2>&1 | head -n 1
Good "git" signature for day@yard.example with ED25519 key SHA256:qDrxOceD6OqfBFwzsfod7hFM+mFnWYKbjnu4QSgYh64

$ head -n 12 CHANGELOG.md
# Changelog

## 1.1.0 - 2026-09-17

### Added

- a json command for the version (a46d19a)

### Fixed

- count prints zero records for empty input (09a43f0)
```

`release: v1.1.0 on bcaf329ccfc1`, and then `Good "git" signature for day@yard.example with ED25519 key SHA256:qDrxOceD6Oqf…`. The word `"git"` in that line is the signature's namespace: SSH signatures carry one, and Git's is `git`, which is how the same key can sign a Git object and an email without either signature being valid in the other's context.

`git cat-file -p v1.1.0` shows what the tag object is, trimmed here to its first twelve lines: an `object` line naming the commit, a `type`, the tag's own name, a `tagger` with a timestamp, a blank line, and then the message — our changelog section, headings intact. Below the message, in the same object, comes the signature, which is why signing a tag signs all of it: change one byte of the notes and the signature fails.

`git tag -v` re-checks that, and `CHANGELOG.md` is now committed with the new section at the top.

```console runnable
$ sh tools/release.sh 1.1.0; echo "again exit status $?"
release: v1.1.0 is already a tag; a released version is never rebuilt
again exit status 1

$ sh tools/release.sh 1.2; echo "shape exit status $?"
release: 1.2 is not a version of three numbers
shape exit status 1

$ printf "x\n" >> README.md; sh tools/release.sh 1.1.1; echo "dirty exit status $?"
release: the tree has uncommitted changes; refusing to release it
dirty exit status 1

$ git checkout -- README.md

$ sh tools/version.sh; echo "version exit status $?"
version: nothing has been committed since v1.1.0
version exit status 1
```

Four refusals, four exit statuses of 1. Releasing `1.1.0` twice is refused because the tag exists. `1.2` is refused for its shape. A dirty tree is refused before anything is written. And asking for the next version when nothing has been committed since the last release gets `version: nothing has been committed since v1.1.0` — the honest answer to "what should the next version be" when the answer is "there is nothing to release".

Each of these is a line of shell. Each of them is also a release incident that did not happen.

## What the release is, in ids

```console runnable
$ cat tools/meta.sh
#!/bin/sh
# meta.sh — what a released version is, in ids that cannot drift
set -e
v=${1:?meta.sh needs a version}
t=$(git rev-parse --verify --quiet "refs/tags/v$v") || {
	echo "meta: there is no tag v$v" >&2
	exit 1
}
git tag -v "v$v" > /dev/null 2>&1 || {
	echo "meta: the signature on v$v does not verify" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'tag %s\n' "$t"
	printf 'object %s\n' "$(git cat-file -t "$t")"
	printf 'commit %s\n' "$(git rev-parse "v$v^{commit}")"
	printf 'tree %s\n' "$(git rev-parse "v$v^{tree}")"
	printf 'describe %s\n' "$(git describe --tags --long "v$v")"
	printf 'notes %s\n' "$(git tag -l --format='%(contents:body)' "v$v" | sha256sum | cut -c1-16)"
	printf 'signer %s\n' "$(git tag -v "v$v" 2>&1 | sed -n 's/.*signature for \([^ ]*\) with.*/\1/p')"
} > release-meta.txt
cat release-meta.txt

$ git rev-parse v1.1.0; git cat-file -t v1.1.0; git rev-parse v1.1.0^{commit}
f2e78835cf1295532837c1ccc2e2e4c56d45d028
tag
bcaf329ccfc1beb63154756cdd6b17de5e400abd

$ sh tools/meta.sh 1.1.0
version 1.1.0
tag f2e78835cf1295532837c1ccc2e2e4c56d45d028
object tag
commit bcaf329ccfc1beb63154756cdd6b17de5e400abd
tree f533d3ae5f09c768762f2b1d29f2f35582fdd611
describe v1.1.0-0-gbcaf329
notes 2a15fd5037d1249b
signer day@yard.example
```

`git rev-parse v1.1.0` prints `f2e78835cf12…` and `git cat-file -t` says that object is a `tag`, while `git rev-parse v1.1.0^{commit}` prints `bcaf329ccfc1…`. Two different ids for the same release: the annotated tag object, and the commit it points at. Lesson [[ci-fundamentals]] met this already on the CI side — a tag push carries the **tag object's** id, so `github.sha` in a tag run is not a commit, and anything that wants the commit has to ask with `^{commit}`.

`meta.sh` writes both, plus the tree, plus `git describe --tags --long v1.1.0` (`v1.1.0-0-gbcaf329`: zero commits past the tag, by construction), plus a short hash of the notes so that an altered changelog is visible as a changed number, plus the signer. It refuses twice before writing anything: no such tag, or a signature that does not verify.

Every line in that file can be re-derived from the repository by anyone. None of it is a sentence somebody typed.

## The release pipeline starts from a tag

```console runnable
$ cat tools/event.sh
#!/bin/sh
# event.sh — the push event a tag would arrive in
set -e
v=${1:?event.sh needs a version}
t=$(git rev-parse --verify --quiet "refs/tags/v$v") || {
	echo "event: there is no tag v$v" >&2
	exit 1
}
cat <<JSON
{
  "ref": "refs/tags/v$v",
  "before": "0000000000000000000000000000000000000000",
  "after": "$t",
  "created": true,
  "deleted": false,
  "repository": { "name": "app", "full_name": "yard/app" },
  "pusher": { "name": "day" }
}
JSON

$ sh tools/event.sh 1.1.0 > events/tag-push.json

$ jq -r ".ref, .after, .created" events/tag-push.json
refs/tags/v1.1.0
f2e78835cf1295532837c1ccc2e2e4c56d45d028
true
```

A tag push event is a small JSON document: the ref that moved, what it pointed at before — forty zeros, because the tag did not exist — what it points at now, and `created: true`. The `after` field is the **tag object's** id, which is why `event.sh` resolves it with `git rev-parse` rather than writing the commit.

```console runnable
$ act push --eventpath events/tag-push.json -P self-hosted=-self-hosted --env REPO="$PWD" 2>&1 | tail -n 20
[tag release/release] ⭐ Run Set up job
[tag release/release]   ✅  Success - Set up job
[tag release/release] ⭐ Run Main what arrived
[tag release/release]   | event push ref refs/tags/v1.1.0 type tag
[tag release/release]   | sha f2e78835cf1295532837c1ccc2e2e4c56d45d028 is a tag
[tag release/release]   ✅  Success - Main what arrived [1.606167ms]
[tag release/release] ⭐ Run Main the version is the tag, and nothing else
[tag release/release]   | version 1.1.0
[tag release/release]   | tag f2e78835cf1295532837c1ccc2e2e4c56d45d028
[tag release/release]   | object tag
[tag release/release]   | commit bcaf329ccfc1beb63154756cdd6b17de5e400abd
[tag release/release]   | tree f533d3ae5f09c768762f2b1d29f2f35582fdd611
[tag release/release]   | describe v1.1.0-0-gbcaf329
[tag release/release]   | notes 2a15fd5037d1249b
[tag release/release]   | signer day@yard.example
[tag release/release]   ✅  Success - Main the version is the tag, and nothing else [13.624417ms]
[tag release/release] ⭐ Run Complete job
[tag release/release] Cleaning up container for job release
[tag release/release]   ✅  Success - Complete job
[tag release/release] 🏁  Job succeeded
```

`act push --eventpath` feeds that event to the workflow, and the ref in it satisfies the workflow's `tags: ["v*"]` filter — on GitHub that filter is what decides whether a run starts at all; locally `act` reads it and runs the job either way, so here it is documentation. Then the job prints what it was given: `event push ref refs/tags/v1.1.0 type tag`, and `sha f2e78835cf12…` — wait for it — `is a tag`. The second step takes the version out of the ref with `${GITHUB_REF#refs/tags/v}` and nothing else: no argument, no file, no guess. `1.1.0`, and the metadata that follows is the same eight lines `meta.sh` printed by hand.

That is the whole shape of a release pipeline. A human decides to release and makes a signed tag; the tag is the event; the pipeline derives everything else. Nothing in the job needs to be told what version it is building, which means nothing in the job can be told the wrong one.

## A breaking change

```console runnable
$ sed -i "s/^count)/tally)/" src/run.sh; git diff --stat
 src/run.sh | 2 +-
 1 file changed, 1 insertion(+), 1 deletion(-)

$ git commit -q -am 'feat!: count is now tally' -m 'BREAKING CHANGE: the count command is called tally.'

$ git log -1 --format="%s%n%n%b"
feat!: count is now tally

BREAKING CHANGE: the count command is called tally.


$ sh tools/version.sh
2.0.0 1 breaking since v1.1.0

$ sh tools/release.sh 2.0.0
release: v2.0.0 on e9452284bfab
signature: Good "git" signature for day@yard.example with ED25519 key SHA256:qDrxOceD6OqfBFwzsfod7hFM+mFnWYKbjnu4QSgYh64

$ git tag -n99 -l v2.0.0
v2.0.0          ## 2.0.0 - 2026-10-21
    
    ### Breaking
    
    - count is now tally (de79258)
    

$ sh tools/meta.sh 2.0.0
version 2.0.0
tag 00341f3a823c00dd71aaf79d41c894b3a8d86bb0
object tag
commit e9452284bfab29e34bfe192973a2790e83096803
tree d7e43f7c325da4cbcc7478cb7be5b264876f39f1
describe v2.0.0-0-ge945228
notes eeae275a14948ead
signer day@yard.example
```

Renaming `count` to `tally` breaks every script that used it, so the commit says so twice: a `!` in the subject, and a `BREAKING CHANGE:` footer explaining what moved. The footer is for people, the `!` is for the tool, and either one alone is enough for the version to come out right.

`sh tools/version.sh` now says `2.0.0 1 breaking since v1.1.0`. One commit, and the major number goes up while the minor and patch go back to zero — because a major release is not "the next one up", it is "the one where the promise changed". The release goes through exactly as before, and the tag's notes lead with `### Breaking`.

The date in this section is the day you ran it, since the commit is yours; everything else — the hashes, the bullet, the version — follows from the history.

## Sorting

```console runnable
$ git tag v1.9.0 v1.1.0^{commit}; git tag v1.10.0 v1.1.0^{commit}

$ git tag -l
v1.0.0
v1.1.0
v1.10.0
v1.9.0
v2.0.0

$ git tag -l --sort=version:refname
v1.0.0
v1.1.0
v1.9.0
v1.10.0
v2.0.0

$ git config set --local tag.sort version:refname; git tag -l
v1.0.0
v1.1.0
v1.9.0
v1.10.0
v2.0.0

$ git describe --tags --abbrev=0 --match "v[0-9]*"
v2.0.0

$ git tag -d v1.9.0 v1.10.0
Deleted tag 'v1.9.0' (was bcaf329)
Deleted tag 'v1.10.0' (was bcaf329)
```

Two more tags, and the default order gives this: `v1.0.0`, `v1.1.0`, `v1.10.0`, `v1.9.0`, `v2.0.0`. `v1.10.0` before `v1.9.0`, because the default is byte order and `1` sorts before `9`. Every project that reaches a double-digit minor meets this, usually in a script that takes the last line of `git tag -l` as the current version.

`--sort=version:refname` knows about the dots and sorts `v1.9.0` before `v1.10.0`. Setting `tag.sort` to the same value makes it the default for this repository, so the next person to run `git tag -l` cannot get the wrong answer. Note what was *not* affected: `git describe --abbrev=0` said `v2.0.0` the whole time, because describe walks the commit graph rather than reading a sorted list — it answers "the nearest tag behind me", which is a different question and immune to this.

## When the tag is not there

```console runnable
$ sh tools/event.sh 2.0.0 > events/tag-push.json; jq -r ".ref, .after" events/tag-push.json
refs/tags/v2.0.0
00341f3a823c00dd71aaf79d41c894b3a8d86bb0

$ sed "s/v2.0.0/v9.9.9/" events/tag-push.json > events/missing.json; jq -r ".ref" events/missing.json
refs/tags/v9.9.9

$ act push --eventpath events/missing.json -P self-hosted=-self-hosted --env REPO="$PWD" > ../missing.log 2>&1; echo "act exit status $?"
act exit status 1

$ tail -n 7 ../missing.log
[tag release/release]   | meta: there is no tag v9.9.9
[tag release/release]   ❌  Failure - Main the version is the tag, and nothing else [1.373542ms]
[tag release/release] exit status 1
[tag release/release] ⭐ Run Complete job
[tag release/release]   ✅  Success - Complete job
[tag release/release] 🏁  Job failed
Error: Job 'release' failed

$ mv ../keys/allowed_signers ../keys/allowed_signers.away

$ git tag -v v2.0.0; echo "verify exit status $?"
object e9452284bfab29e34bfe192973a2790e83096803
type commit
tag v2.0.0
tagger Day Baker <day@yard.example> 1792594155 +0000

## 2.0.0 - 2026-10-21

### Breaking

- count is now tally (de79258)

Good "git" signature with ED25519 key SHA256:qDrxOceD6OqfBFwzsfod7hFM+mFnWYKbjnu4QSgYh64
Unable to open allowed keys file "/home/learner/lab/delivery/versioning/keys/allowed_signers": No such file or directory
sig_find_principals: sshsig_find_principal: No such file or directory
No principal matched.
verify exit status 1

$ sh tools/meta.sh 2.0.0; echo "meta exit status $?"
meta: the signature on v2.0.0 does not verify
meta exit status 1

$ mv ../keys/allowed_signers.away ../keys/allowed_signers

$ sh tools/meta.sh 2.0.0 | tail -n 2
notes eeae275a14948ead
signer day@yard.example
```

Two last failures, both of which a release pipeline will meet.

The first is an event naming a tag that does not exist — the kind of thing a hand-edited replay or a deleted tag produces. The ref filter is satisfied, the job starts, and `meta.sh` refuses: `meta: there is no tag v9.9.9`, the step fails, the job fails, and `act` exits 1. A pipeline that trusted the ref name and carried on would have published a release with no object behind it.

The second is more interesting. With `allowed_signers` moved out of the way, `git tag -v` prints `Good "git" signature with ED25519 key SHA256:qDrxOceD6Oqf…` and then refuses anyway: `Unable to open allowed keys file`, `No principal matched.`, exit status 1. The signature is mathematically fine; what is missing is anyone willing to say that key belongs to someone who may cut releases. `meta.sh` turns that into `the signature on v2.0.0 does not verify` and writes nothing. Put the file back and the metadata is written again, signer and all.

That distinction — a valid signature against a trusted signer — is the whole subject of [[signing-and-releases]], and it is why the verification step belongs *in* the release tooling rather than in a human's checklist.

The next lesson takes the artifact and the digest this one named and moves them: into a running service, one strategy at a time, with the recorded digest as the only thing that decides what runs.
```task
id: ver-the-version-the-commits-decided
title: The version the commits decided
goal: |
  `~/lab/delivery/deciding` holds the lab: a project in `work` whose history is written in the Conventional Commits style, a `v1.0.0` tag five commits back, and five tools in `tools`.

  Ask the tooling what the next version should be, then add commits and ask again, so that each answer is the history's answer rather than yours. Record the decision as the history stands, then commit a `fix:` change and record it again, then commit a change that renames the `json` command to `kv` — breaking every caller — and record it a third time. The breaking commit must say so both ways: a `!` before the colon in its subject, and a `BREAKING CHANGE:` line in its body.

  Write four files in the lab directory:

  - `before.txt`: what the version tool printed before you committed anything;
  - `afterfix.txt`: what it printed after the fix;
  - `afterbreak.txt`: what it printed after the breaking change;
  - `last.txt`: the name of the last released tag, and nothing else on the line.
hints:
  - '`sh tools/version.sh` decides, and prints its reasoning on the same line.'
  - 'The last released tag is one command: `git describe --tags --abbrev=0 --match "v[0-9]*"`.'
  - 'A multi-paragraph message is two `-m` options: the first is the subject, the second becomes the body.'
  - 'Single-quote a subject containing `!` so the shell leaves it alone.'
  - 'Nothing here needs a new tag — the question is what the next version *would* be.'
checks:
  - name: Seven commits since the release
    run: 'cd /home/learner/lab/delivery/deciding/work && git rev-list --count --no-merges v1.0.0..HEAD'
    expect: "7"
  - name: The decision before anything was added
    run: 'cd /home/learner/lab/delivery/deciding && cut -d" " -f1 before.txt'
    expect: "1.1.0"
  - name: A fix did not change it
    run: 'cd /home/learner/lab/delivery/deciding && cut -d" " -f1 afterfix.txt'
    expect: "1.1.0"
  - name: The breaking change did
    run: 'cd /home/learner/lab/delivery/deciding && cut -d" " -f1 afterbreak.txt'
    expect: "2.0.0"
  - name: And the tool says why
    run: 'cd /home/learner/lab/delivery/deciding && grep -c "breaking since v1.0.0" afterbreak.txt'
    expect: "1"
  - name: The subject marks the break
    run: 'cd /home/learner/lab/delivery/deciding/work && git log -1 --format=%s | grep -c "!:"'
    expect: "1"
  - name: And the body explains it
    run: 'cd /home/learner/lab/delivery/deciding/work && git log -1 --format=%b | grep -c "^BREAKING CHANGE:"'
    expect: "1"
  - name: No release was cut
    run: 'cd /home/learner/lab/delivery/deciding && cat last.txt'
    expect: "v1.0.0"
setup: |
  VERSION_DIR=/home/learner/lab/delivery/deciding
  @include shared/version-start.sh
solution: |
  D=/home/learner/lab/delivery/deciding
  cd $D/work
  sh tools/version.sh > $D/before.txt
  git describe --tags --abbrev=0 --match "v[0-9]*" > $D/last.txt
  sed -i "s/no such command/unknown command/" src/run.sh
  git commit -qam 'fix: the error message says unknown command'
  sh tools/version.sh > $D/afterfix.txt
  sed -i "s/^json)/kv)/" src/run.sh
  git commit -qam 'feat!: the json command is now kv' -m 'BREAKING CHANGE: the json command is called kv.'
  sh tools/version.sh > $D/afterbreak.txt
```
```task
id: ver-the-notes-inside-the-tag
title: The notes inside the tag
goal: |
  `~/lab/delivery/releasing` holds the same lab.

  Cut the `1.1.0` release with the tooling, then read back what the release *is* — not from your notes, from the repository. Release `1.1.0`, and write three files in the lab directory:

  - `notes.txt`: the contents of the release tag — the message it carries, with its markdown headings exactly as the changelog had them;
  - `verified.txt`: everything `git tag -v` says about that tag, both of its output streams;
  - `meta.txt`: the release metadata, as the metadata tool writes it.

  The tag's message is a changelog section, so a heading that has gone missing means something ate it.
hints:
  - '`sh tools/release.sh 1.1.0` writes the changelog, commits it and makes the tag.'
  - '`git tag -l --format="%(contents)" v1.1.0` prints a tag''s contents unindented; `git tag -n99 -l` prints the message indented, which is for reading, not for grepping.'
  - '`git tag -v` writes its verdict to standard error, so collect it with `2>&1`.'
  - '`sh tools/meta.sh 1.1.0` both writes and prints the metadata.'
checks:
  - name: The tag is an object of its own
    run: 'cd /home/learner/lab/delivery/releasing/work && git cat-file -t v1.1.0'
    expect: "tag"
  - name: The notes kept their version heading
    run: 'cd /home/learner/lab/delivery/releasing && grep -c "^## 1.1.0 - " notes.txt'
    expect: "1"
  - name: And both of their sections
    run: 'cd /home/learner/lab/delivery/releasing && grep -c "^### " notes.txt'
    expect: "2"
  - name: The feature is in them, with its commit
    run: 'cd /home/learner/lab/delivery/releasing && grep -c "a json command for the version (" notes.txt'
    expect: "1"
  - name: The signature verifies as the lab identity
    run: 'cd /home/learner/lab/delivery/releasing && grep -c "signature for day@yard.example" verified.txt'
    expect: "1"
  - name: The metadata names the tag object and the commit
    run: 'cd /home/learner/lab/delivery/releasing/work && [ "$(sed -n "s/^tag //p" ../meta.txt)" = "$(git rev-parse v1.1.0)" ] && [ "$(sed -n "s/^commit //p" ../meta.txt)" = "$(git rev-parse v1.1.0^{commit})" ] && echo both || echo not-both'
    expect: "both"
  - name: Which are two different ids
    run: 'cd /home/learner/lab/delivery/releasing/work && [ "$(git rev-parse --verify --quiet refs/tags/v1.1.0)" != "$(git rev-parse --verify --quiet refs/tags/v1.1.0^{commit})" ] && git rev-parse --verify --quiet refs/tags/v1.1.0 > /dev/null && echo annotated || echo lightweight'
    expect: "annotated"
  - name: The release is zero commits past its tag
    run: 'cd /home/learner/lab/delivery/releasing && grep -cE "^describe v1.1.0-0-g[0-9a-f]{7,}$" meta.txt'
    expect: "1"
  - name: And the changelog section is in the released commit
    run: 'cd /home/learner/lab/delivery/releasing/work && git show v1.1.0:CHANGELOG.md | grep -c "^## 1.1.0 - "'
    expect: "1"
setup: |
  VERSION_DIR=/home/learner/lab/delivery/releasing
  @include shared/version-start.sh
solution: |
  D=/home/learner/lab/delivery/releasing
  cd $D/work
  sh tools/release.sh 1.1.0 > /dev/null
  git tag -l --format="%(contents)" v1.1.0 > $D/notes.txt
  git tag -v v1.1.0 > $D/verified.txt 2>&1
  sh tools/meta.sh 1.1.0 > $D/meta.txt
```
```task
id: ver-the-releases-that-are-refused
title: The releases that are refused
goal: |
  `~/lab/delivery/refusing` holds the same lab.

  Release `1.1.0`, then try three things a release must refuse and collect what it said. In order: release `1.1.0` a second time; leave a line in `README.md` uncommitted and try to release `1.1.1`; put the file back and ask the version tool for the next version when nothing has been committed since the release.

  Write four files in the lab directory:

  - `twice.txt`: what the second release of `1.1.0` complained about;
  - `dirty.txt`: what the release of `1.1.1` complained about;
  - `nothing.txt`: what the version tool complained about;
  - `statuses.txt`: the three exit statuses, one per line, in that order.

  Each refusal goes to standard error, and the repository must be left clean, with no tag for a version that was never released.
hints:
  - 'A refusal is a message on standard error and a non-zero status: `cmd 2> file > /dev/null` keeps the one you want.'
  - '`$?` is the status of the command that just ran, and the next command replaces it — so write it down immediately.'
  - '`git checkout -- README.md` undoes an uncommitted edit to one file.'
  - 'Appending to `statuses.txt` is `>>`; the first one can use `>`.'
checks:
  - name: Three statuses were recorded
    run: 'cd /home/learner/lab/delivery/refusing && wc -l < statuses.txt'
    expect: "3"
  - name: All three refused
    run: 'cd /home/learner/lab/delivery/refusing && grep -c "^1$" statuses.txt'
    expect: "3"
  - name: The second release named the tag
    run: 'cd /home/learner/lab/delivery/refusing && grep -c "already a tag" twice.txt'
    expect: "1"
  - name: The dirty tree was refused for being dirty
    run: 'cd /home/learner/lab/delivery/refusing && grep -c "uncommitted changes" dirty.txt'
    expect: "1"
  - name: And the version tool had nothing to go on
    run: 'cd /home/learner/lab/delivery/refusing && grep -c "nothing has been committed since v1.1.0" nothing.txt'
    expect: "1"
  - name: One version was released and the other was not
    run: 'cd /home/learner/lab/delivery/refusing/work && git rev-parse --verify --quiet refs/tags/v1.1.0 > /dev/null && ! git rev-parse --verify --quiet refs/tags/v1.1.1 > /dev/null && echo one-of-the-two || echo both-or-neither'
    expect: "one-of-the-two"
  - name: Only the two releases are tagged
    run: 'cd /home/learner/lab/delivery/refusing/work && git tag -l | wc -l'
    expect: "2"
  - name: The release commit is the one on top
    run: 'cd /home/learner/lab/delivery/refusing/work && git log -1 --format=%s'
    expect: "release: 1.1.0"
  - name: And the tree was left clean
    run: 'cd /home/learner/lab/delivery/refusing/work && git rev-parse --verify --quiet refs/tags/v1.1.0 > /dev/null && git diff --quiet HEAD && echo clean || echo not-clean'
    expect: "clean"
setup: |
  VERSION_DIR=/home/learner/lab/delivery/refusing
  @include shared/version-start.sh
solution: |
  D=/home/learner/lab/delivery/refusing
  cd $D/work
  sh tools/release.sh 1.1.0 > /dev/null
  sh tools/release.sh 1.1.0 2> $D/twice.txt > /dev/null
  echo $? > $D/statuses.txt
  echo "a line nobody committed" >> README.md
  sh tools/release.sh 1.1.1 2> $D/dirty.txt > /dev/null
  echo $? >> $D/statuses.txt
  git checkout -- README.md
  sh tools/version.sh 2> $D/nothing.txt > /dev/null
  echo $? >> $D/statuses.txt
```
```task
id: ver-the-tag-is-the-version
title: The tag is the version
goal: |
  `~/lab/delivery/tagging` holds the same lab, and `.github/workflows/tag.yml` is a workflow that runs on a tag push and takes the version from the ref it was given.

  Release `1.1.0`, build the push event that tag would have arrived in, and run the workflow from it. Write four files in the lab directory:

  - `event.json`: the push event for the tag;
  - `kind.txt`: the kind of object the event's `after` field names, as Git reports it, and nothing else on the line;
  - `run.txt`: everything the pipeline run printed, both streams;
  - `version.txt`: the version the job derived, and nothing else on the line.

  The job runs on the machine, so the run needs `-P self-hosted=-self-hosted` and the repository path in `REPO`. The event is not a workflow file, so it goes to `act` as `--eventpath`.
hints:
  - '`sh tools/event.sh 1.1.0` prints the event; the tool refuses if the tag is not there yet.'
  - '`git cat-file -t <id>` names the kind of an object.'
  - 'The job writes its metadata into the repository, and one of its lines is the version.'
  - 'An `--eventpath` is read before the job starts, so a relative path is read relative to where `act` was started.'
checks:
  - name: The event names the tag ref
    run: 'cd /home/learner/lab/delivery/tagging && grep -c "refs/tags/v1.1.0" event.json'
    expect: "1"
  - name: And says the tag is new
    run: 'cd /home/learner/lab/delivery/tagging && grep -c "0000000000000000000000000000000000000000" event.json'
    expect: "1"
  - name: What it points at is a tag object
    run: 'cd /home/learner/lab/delivery/tagging && cat kind.txt'
    expect: "tag"
  - name: The job was told the ref and its type
    run: 'cd /home/learner/lab/delivery/tagging && grep -c "ref refs/tags/v1.1.0 type tag" run.txt'
    expect: "1"
  - name: The run finished
    run: 'cd /home/learner/lab/delivery/tagging && grep -c "Job succeeded" run.txt'
    expect: "1"
  - name: The version came out of the ref
    run: 'cd /home/learner/lab/delivery/tagging && cat version.txt'
    expect: "1.1.0"
  - name: The metadata the job wrote names the tag object
    run: 'cd /home/learner/lab/delivery/tagging/work && grep -c "^tag $(git rev-parse v1.1.0)$" release-meta.txt'
    expect: "1"
  - name: And the commit under it
    run: 'cd /home/learner/lab/delivery/tagging/work && grep -c "^commit $(git rev-parse v1.1.0^{commit})$" release-meta.txt'
    expect: "1"
setup: |
  VERSION_DIR=/home/learner/lab/delivery/tagging
  @include shared/version-start.sh
solution: |
  D=/home/learner/lab/delivery/tagging
  cd $D/work
  sh tools/release.sh 1.1.0 > /dev/null
  sh tools/event.sh 1.1.0 > $D/event.json
  git cat-file -t "$(sed -n 's/.*"after": "\([0-9a-f]*\)".*/\1/p' $D/event.json)" > $D/kind.txt
  act push --eventpath $D/event.json -P self-hosted=-self-hosted --env REPO="$PWD" > $D/run.txt 2>&1
  sed -n "s/^version //p" release-meta.txt > $D/version.txt
```
```quiz
id: ver-why-the-ladder
question: "A release range contains one commit marked `feat!:` with a `BREAKING CHANGE:` footer and nine ordinary `feat:` commits. `version.sh` reports `2.0.0 1 breaking since v1.1.0` — one major step and nothing else. Why is that the right answer rather than a major step plus nine minor ones?"
options:
  - id: a
    text: "A version number describes the compatibility of the release as a whole, and once anything in it breaks compatibility the whole release is breaking; the minor and patch fields reset because they count additions and fixes made *within* the current promise"
    correct: true
  - id: b
    text: "SemVer allows only one field to change per release, so the tool has to pick the largest and discard the others"
  - id: c
    text: "The nine features are not counted because `--grep` stops at the first matching commit, so only the breaking one was ever seen"
  - id: d
    text: "The features would be counted if they had scopes; a bare `feat:` subject is advisory and only `feat(scope):` increments the minor number"
explanation: |
  The three fields are not three counters. They say what a consumer has to do to adopt the release: a major step means read the notes and change your code, a minor step means you may use something new, a patch step means nothing of yours changes. A release that breaks one thing and adds nine needs the first of those answers, and saying `2.9.0` would claim the nine additions are safe to adopt without reading anything — which they are, except for the part that isn't. That is why `version.sh` is a ladder of `if`/`elif` rather than three independent counts, and why the minor and patch fields go to zero: they are counts *inside* a promise, and the promise has just been replaced. Answer **b** states a rule SemVer does not have — it is about what each field means, not about how many may move. Answer **c** misreads `--grep`, which filters the whole range and does not stop at a match; the lesson's tool counts features separately and they really are nine. Answer **d** invents a distinction: a scope is an optional note about *where* the change landed, and `feat:` and `feat(cli):` carry exactly the same weight.
```
```quiz
id: ver-what-cleanup-verbatim-is-for
question: "`git tag -a notes-test -F .git/release-notes.txt` was given a file beginning with `## 1.1.0 - 2026-09-17` and containing `### Added` and `### Fixed`. Reading the tag back with `git tag -n99 -l` shows the bullets and none of the headings. What happened, and what prevents it?"
options:
  - id: a
    text: "Git's default message cleanup strips lines starting with `#`, because in an editor those are its own instruction lines; `--cleanup=verbatim` turns the stripping off and keeps the message exactly as given"
    correct: true
  - id: b
    text: "`-F` reads only the body of a message and discards any line that looks like a heading; `-m` would have kept them, one option per line"
  - id: c
    text: "The headings were kept but `git tag -n99 -l` prints only lines it recognises as prose; `git cat-file -p` would have shown them"
  - id: d
    text: "Markdown is not valid in a tag message because the object format reserves `#` for the header block, so the headings have to be written as `**1.1.0**` instead"
explanation: |
  Git has one message-cleanup policy and it is tuned for the editor: when it opens an editor for a commit or a tag it writes instruction lines beginning with `#`, and the default `strip` cleanup removes them so you do not have to. Hand the same path a markdown file and the policy cannot tell your headings from its own comments — so they go, silently, and the tag looks fine until someone reads it. `--cleanup=verbatim` is the switch that says the message is already exactly what it should be, which is why the lesson's `release.sh` passes it. The contrast is worth doing once by hand, because nothing warns you. Answer **b** describes a behaviour `-F` does not have; it reads the file whole and then cleanup is applied, the same cleanup `-m` gets. Answer **c** is checkable and false — `git tag -n99 -l` prints the message, and `cat-file -p` on `notes-test` shows the same stripped text, because the stripping happened when the object was written. Answer **d** confuses the object's header block, which Git writes itself, with the message after it; markdown in a tag message is ordinary text.
```
```quiz
id: ver-the-sha-on-a-tag-push
question: "A workflow triggered by `on: push: tags: [v*]` runs for the tag `v1.1.0`, which is an annotated, signed tag. The job echoes `git cat-file -t $GITHUB_SHA` and gets `tag`. What does that mean for a step that wants the source the release was cut from?"
options:
  - id: a
    text: "`GITHUB_SHA` is the id of the tag object, not of a commit, so anything that needs the commit or its tree must resolve it — `git rev-parse $GITHUB_SHA^{commit}` — and anything that passes it straight to a build argument will record an id that is not a commit at all"
    correct: true
  - id: b
    text: "The tag is broken: a push event always carries a commit id, so `cat-file -t` returning `tag` means the tag object was pushed without its commit and the checkout is incomplete"
  - id: c
    text: "Nothing in particular, because Git dereferences tag objects automatically wherever a commit is expected, including in `git archive`, `git log` and a build argument recorded into an image label"
  - id: d
    text: "It means the workflow was triggered by the tag rather than by a commit, so the source has to come from the `before` field of the event, which holds the commit the tag was made on"
explanation: |
  An annotated tag is its own object — a pointer to a commit, plus a name, a tagger, a message and, here, a signature — and a tag push event names that object, which is exactly why the lesson prints the type rather than assuming it. Most Git commands do dereference it for you, which is what makes this a quiet bug: `git log $GITHUB_SHA` and `git archive $GITHUB_SHA` behave, and then the id gets written into an image label or a metadata file and names something no commit lookup will ever find. `^{commit}` is the fix, and the lesson's `meta.sh` records both ids side by side so the difference is visible rather than inferred. Answer **b** invents a failure; pushing a tag pushes the commit it needs, and `tag` is simply the truth about the object. Answer **c** is right about the convenience and wrong about the conclusion — automatic dereferencing is why the problem surfaces late, not why it is absent. Answer **d** misreads the event: `before` is what the ref pointed at previously, which for a new tag is forty zeros.
```
```quiz
id: ver-why-version-refname
question: "`git tag -l` in a repository with five release tags prints `v1.0.0`, `v1.1.0`, `v1.10.0`, `v1.9.0`, `v2.0.0` — with `v1.10.0` ahead of `v1.9.0`. Meanwhile `git describe --tags --abbrev=0` has been answering `v2.0.0` correctly the whole time. What is going on?"
options:
  - id: a
    text: "`git tag -l` lists refs in byte order, where `1` precedes `9`, and `--sort=version:refname` (or `tag.sort` set to it) compares the numbers instead; `describe` is unaffected because it walks the commit graph for the nearest reachable tag rather than reading a sorted list"
    correct: true
  - id: b
    text: "`git tag -l` sorts by the date each tag was created, so the order reflects when `v1.10.0` and `v1.9.0` were made rather than their numbers"
  - id: c
    text: "`describe` and `tag -l` use the same ordering, and the agreement is luck: `v2.0.0` happens to sort last as well as being the newest, so the same bug is simply invisible in `describe`"
  - id: d
    text: "The tags are listed correctly and `v1.10.0` really does precede `v1.9.0`, because SemVer compares version strings as text and `1.10` is an earlier version than `1.9`"
explanation: |
  Two different questions with two different implementations. `git tag -l` is a ref listing, and a listing's default order is lexicographic over the ref names, which knows nothing about dots or digits — so `v1.10.0` lands between `v1.1.0` and `v1.9.0`, and any script taking the last line as the current version gets the wrong answer the moment a project reaches a double-digit minor. `--sort=version:refname` compares the numeric fields, and `git config set tag.sort version:refname` makes that the repository's default so the next person cannot be caught by it. `describe` never consulted the list: it walks backwards through the commit graph and reports the first tag it reaches, which is why it kept saying `v2.0.0`. Answer **b** describes `--sort=creatordate`, which is available and not the default. Answer **c** is disproved by the lesson in two commands — the extra tags point at an older commit, and `describe` ignores them entirely. Answer **d** has SemVer backwards: it compares each field numerically, so `1.9.0` precedes `1.10.0`, and the text comparison is exactly the bug.
```
