---
id: building-artifacts
title: "Building artifacts"
summary: "A release is a set of bytes and a claim about where they came from. This lesson builds both from a commit rather than from the working tree: `git archive` as the only build input, a tarball and a runnable bundle with their checksums, an image built from the same archive with the commit in a label, a push to a loopback registry, and the digest the registry gives back — asked four ways and proved to be the hash of the manifest. It shows what is reproducible and what is not, what a tag promises and what a digest promises, and ends by rebuilding a finished release from its tag, byte for byte."
minutes: 120
objectives:
  - "Make the build input a commit rather than a checkout, and show that an uncommitted edit cannot reach the artifact"
  - "Produce a source tarball, a runnable bundle and a `SHA256SUMS` file, and check them with `sha256sum -c`"
  - "Build an image from the same archive on standard input and carry the commit in `org.opencontainers.image.revision`"
  - "Separate what is reproducible — the archive, the checksums, the layers — from what is not, and pin the rest with `SOURCE_DATE_EPOCH` and `--provenance=false`"
  - "Push to a loopback registry and read the digest from the push, from `crane`, from `skopeo` and from the registry's own headers"
  - "Explain what an image digest is the hash of, and why a tag that moves cannot be a release identity"
  - "Write a release record whose every line can be re-derived, and refuse to write one for files that have changed since the build"
  - "Store the release's files in the same registry as an OCI artifact, and name what that transport does not carry"
  - "Rebuild a finished release from its tag and compare the result with what was published"
sources:
  - title: "git archive"
    url: https://git-scm.com/docs/git-archive
  - title: "docker build"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/
  - title: "OCI image manifest specification"
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
  - title: "Distribution specification: pulling manifests"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#pulling-manifests
resources:
  - title: "Reproducible builds"
    url: https://reproducible-builds.org/docs/
    kind: docs
    note: "What has to be pinned before two builds of the same source agree, timestamps first."
  - title: "Build reproducibility with BuildKit"
    url: https://docs.docker.com/build/ci/github-actions/reproducible-builds/
    kind: docs
    note: "`SOURCE_DATE_EPOCH` in a build, and what it does and does not pin."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: reference
    note: "The standard label names, including `org.opencontainers.image.revision`."
  - title: "ORAS"
    url: https://oras.land/docs/
    kind: tool
    note: "Pushing and pulling files that are not images through a registry."
---

A release is two things that get confused with each other. It is a set of bytes — a tarball, a program, an image — and it is a claim about where those bytes came from. The bytes are easy. The claim is where releases go wrong, and it goes wrong in the same way every time: the bytes were made from whatever happened to be in somebody's working directory, and the claim names a commit that nobody checked.

This lesson builds a release the other way round. The commit comes first, and it is the only input the build is allowed to read. Everything else — the tarball, the bundle, the image, the digest, the record — is derived from it, and every derived thing can be re-derived later by anyone who has the commit. That is the whole discipline, and it costs about forty lines of shell.

The lab is a small project with four tools and a two-job pipeline.

```console runnable
$ git log --oneline
81666c8 the tool, and the tools that release it

$ git tag
v1.0.0

$ find . -type f -not -path "./.git/*" | sort
./.github/workflows/release.yml
./.gitignore
./Dockerfile
./src/report.sh
./src/run.sh
./tools/build.sh
./tools/image.sh
./tools/publish.sh
./tools/record.sh

$ cat .github/workflows/release.yml
name: release
on: [push]
# the version is written here for now; the next lesson takes it from the tag instead
env:
  VERSION: "1.0.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: the files this commit makes
        run: |
          cd "$REPO"
          sh tools/build.sh HEAD
      - name: the image this commit makes
        run: |
          cd "$REPO"
          sh tools/image.sh HEAD
  publish:
    needs: build
    runs-on: self-hosted
    steps:
      - name: into the registry
        run: |
          cd "$REPO"
          sh tools/publish.sh
      - name: what went out
        run: |
          cd "$REPO"
          sh tools/record.sh
```

Four tools, in the order a release uses them. `build.sh` makes the files, `image.sh` makes the image, `publish.sh` pushes it, `record.sh` writes down what happened. The pipeline has a `build` job and a `publish` job, the second depending on the first, and both run on `self-hosted` — the machine, not a container — because they need the repository and the engine that is already here. [[ci-fundamentals]] covers what `runs-on` selects and what `needs` guarantees.

The version is written into the workflow's `env` block for now, which is the one thing here that is not derived from the repository. [[signing-and-releases]] and the next lesson take the version from a tag instead, which is where it belongs; today it is a constant so that nothing distracts from what the build reads.

There is also a `v1.0.0` tag, which does not matter yet. It matters at the end.

## The thing the build is allowed to read

`git archive` writes a tar stream of a single tree: a commit's content, as the commit holds it, with nothing from the working directory.

```console runnable
$ git archive --format=tar HEAD | tar -tvf -
drwxrwxr-x root/root         0 2026-10-21 14:33 .github/
drwxrwxr-x root/root         0 2026-10-21 14:33 .github/workflows/
-rw-rw-r-- root/root       662 2026-10-21 14:33 .github/workflows/release.yml
-rw-rw-r-- root/root        12 2026-10-21 14:33 .gitignore
-rw-rw-r-- root/root       252 2026-10-21 14:33 Dockerfile
drwxrwxr-x root/root         0 2026-10-21 14:33 src/
-rw-rw-r-- root/root       134 2026-10-21 14:33 src/report.sh
-rwxrwxr-x root/root       297 2026-10-21 14:33 src/run.sh
drwxrwxr-x root/root         0 2026-10-21 14:33 tools/
-rwxrwxr-x root/root      1030 2026-10-21 14:33 tools/build.sh
-rwxrwxr-x root/root       614 2026-10-21 14:33 tools/image.sh
-rwxrwxr-x root/root       485 2026-10-21 14:33 tools/publish.sh
-rwxrwxr-x root/root       953 2026-10-21 14:33 tools/record.sh

$ git archive --format=tar HEAD | sha256sum
e0be7468fd02a168a6068588c8c9d657867246ff72007482d05fe8ed640cf192  -

$ git archive --format=tar HEAD | sha256sum
e0be7468fd02a168a6068588c8c9d657867246ff72007482d05fe8ed640cf192  -

$ printf "echo \"a line nobody committed\"\n" >> src/run.sh

$ git status --short
 M src/run.sh

$ git archive --format=tar HEAD | sha256sum
e0be7468fd02a168a6068588c8c9d657867246ff72007482d05fe8ed640cf192  -

$ tail -n 1 src/run.sh
echo "a line nobody committed"

$ git archive --format=tar HEAD | tar -xOf - src/run.sh | tail -n 1
esac

$ git checkout -- src/run.sh
```

Read the listing first. Every entry says `root/root`, and every timestamp is the same — the commit's own time, not the time the archive was made. Modes survive in the one bit Git tracks: `src/run.sh` and the four tools are `-rwxrwxr-x`, the rest are `-rw-rw-r--`. There is no `.git` directory in it, because that is not part of the tree, and the `.gitignore` is in it, because that is.

Then the important part: the same command, twice, with the same hash. `e0be7468fd02a168a6068588c8c9d657867246ff72007482d05fe8ed640cf192` both times. A tar file of a directory is normally the opposite of reproducible — entry order depends on the filesystem, timestamps and owners come from whatever made it — but `git archive` has none of that to work with. It walks a tree object, whose entries are already sorted and whose content is already fixed, and it takes its one timestamp from the commit. Two archives of the same commit are the same bytes on any machine, in any directory, at any time.

That is what makes it a build input rather than a convenience. And the proof is the edit: after appending a line to `src/run.sh`, `git status --short` reports ` M src/run.sh`, the archive's hash is *unchanged*, and the last line of the archived `src/run.sh` is still `esac` while the last line of the file on disk is the new `echo`. The working tree can be in any state at all; the archive of `HEAD` does not notice.

One attribute does change what an archive holds: `export-ignore`, set in `.gitattributes`, keeps paths out of archives while leaving them in the repository — how projects ship a tarball without their CI configuration. [[attributes-and-portability]] covers the attribute system it belongs to.

## The files

```console runnable
$ cat tools/build.sh
#!/bin/sh
# build.sh — the files a release is made of, taken from a commit rather than from the tree
set -e
rev=${1:?build.sh needs a commit}
v=${VERSION:?build.sh needs VERSION in the environment}
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "build: $rev is not a commit in this repository" >&2
	exit 1
}

rm -rf dist
mkdir -p dist

t=$(mktemp -d)
git archive --format=tar "$c" | tar -xf - -C "$t"
git archive --format=tar.gz --prefix="app-$v/" "$c" > "dist/app-$v.tar.gz"

printf '#!/bin/sh\n' > dist/app
printf '# app %s, built from %s\n' "$v" "$c" >> dist/app
printf 'VERSION=%s\n' "$v" >> dist/app
printf 'REVISION=%s\n' "$c" >> dist/app
awk -v inc="$t/src/report.sh" '
/^\. / { while ((getline line < inc) > 0) print line; next }
/^#!/ { next }
{ print }
' "$t/src/run.sh" >> dist/app
chmod +x dist/app
rm -rf "$t"

printf '%s\n' "$c" > dist/commit.txt
( cd dist && sha256sum app "app-$v.tar.gz" > SHA256SUMS )
printf 'build: app %s from %s\n' "$v" "$(git rev-parse --short=12 "$c")"
cat dist/SHA256SUMS
```

The script is short enough to read in one pass, and every line of it is about not trusting the directory it runs in.

`rev=${1:?build.sh needs a commit}` makes the revision mandatory: with no argument, the shell prints the message and exits non-zero rather than quietly building something. `v=${VERSION:?...}` does the same for the version. Then `git rev-parse --verify --quiet "$rev^{commit}"` turns whatever was asked for into one full commit id, or fails. `--verify` means *this must be exactly one object*, `--quiet` suppresses Git's own error so the script can print a better one, and `^{commit}` follows a tag object through to the commit it names, so `v1.0.0` and `HEAD` and a raw sha all arrive at the same kind of answer. From that line on, the script works with `$c`, a 40-character commit id, and never looks at `HEAD` again.

`rm -rf dist; mkdir -p dist` is the same hygiene the pipeline in [[testing-in-pipelines]] used before its suite: an output directory that might hold something from an earlier run is an output directory that can make this run lie.

Then the two artifacts, both from `$c`. The tarball is `git archive --format=tar.gz --prefix="app-$v/"`, which is the conventional shape of a source release: one top-level directory named after the version, so unpacking it in a shared directory cannot scatter files. The bundle is assembled from a temporary extraction of the same archive: a shebang, a comment naming the version and commit, the version and the commit as variables, and then `src/run.sh` with its own shebang dropped and its `. report.sh` line replaced by the content of `report.sh`. That is what the `awk` program does — `getline line < inc` reads the included file line by line where the source line was, `next` skips the line that asked for it, and the `/^#!/` rule drops the inner shebang. The result is a single file with no dependencies, which is why `chmod +x` at the end is enough to make it a program.

Last, the checksums, written from inside `dist` so the names in the file are bare — `app`, not `dist/app` — and the commit, written to `dist/commit.txt`. Those two files are what everything downstream reads.

```console runnable
$ VERSION=1.0.0 sh tools/build.sh HEAD
build: app 1.0.0 from 81666c80faa2
b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ ls -l dist
total 16
-rw-r--r-- 1 learner learner  153 Oct 21 14:33 SHA256SUMS
-rwxr-xr-x 1 learner learner  530 Oct 21 14:33 app
-rw-r--r-- 1 learner learner 2287 Oct 21 14:33 app-1.0.0.tar.gz
-rw-r--r-- 1 learner learner   41 Oct 21 14:33 commit.txt

$ cat dist/app
#!/bin/sh
# app 1.0.0, built from 81666c80faa20bbca60368420ce835067ac1b583
VERSION=1.0.0
REVISION=81666c80faa20bbca60368420ce835067ac1b583
# run.sh — the command this project ships
VERSION=${VERSION:-0.0.0}
REVISION=${REVISION:-unknown}
# report.sh — how the tool describes itself
report_version() {
	printf 'kv %s\n' "$VERSION"
	printf 'built from %s\n' "$REVISION"
}
case ${1:-version} in
version)
	report_version
	;;
count)
	awk 'END { print NR " records" }'
	;;
*)
	echo "run.sh: no such command: $1" >&2
	exit 2
	;;
esac

$ ./dist/app
kv 1.0.0
built from 81666c80faa20bbca60368420ce835067ac1b583

$ seq 7 | ./dist/app count
7 records

$ tar -tzvf dist/app-1.0.0.tar.gz
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.0/
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.0/.github/
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.0/.github/workflows/
-rw-rw-r-- root/root       662 2026-10-21 14:33 app-1.0.0/.github/workflows/release.yml
-rw-rw-r-- root/root        12 2026-10-21 14:33 app-1.0.0/.gitignore
-rw-rw-r-- root/root       252 2026-10-21 14:33 app-1.0.0/Dockerfile
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.0/src/
-rw-rw-r-- root/root       134 2026-10-21 14:33 app-1.0.0/src/report.sh
-rwxrwxr-x root/root       297 2026-10-21 14:33 app-1.0.0/src/run.sh
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.0/tools/
-rwxrwxr-x root/root      1030 2026-10-21 14:33 app-1.0.0/tools/build.sh
-rwxrwxr-x root/root       614 2026-10-21 14:33 app-1.0.0/tools/image.sh
-rwxrwxr-x root/root       485 2026-10-21 14:33 app-1.0.0/tools/publish.sh
-rwxrwxr-x root/root       953 2026-10-21 14:33 app-1.0.0/tools/record.sh
```

`build: app 1.0.0 from 81666c80faa2` names what was built and the commit it came from, and then the two hashes. `dist` holds four files: the two artifacts, `SHA256SUMS`, and `commit.txt` with the full commit id.

The bundle is worth reading in full, because it is the clearest example of what "derived from a commit" means. Its second line says `# app 1.0.0, built from 81666c80faa20bbca60368420ce835067ac1b583`. Lines three and four set `VERSION` and `REVISION` to constants. Then comes the code from the commit, with `report.sh` spliced in where the `.` line was — and the two `${VERSION:-0.0.0}` and `${REVISION:-unknown}` defaults left in place, which do nothing here because the values above them are already set, and matter when the same file runs from a checkout where they are not. Running it prints `kv 1.0.0` and `built from 81666c80faa2…`: the program knows its own version and its own commit, because the build put them there.

`seq 7 | ./dist/app count` prints `7 records`, which is only here to show the thing does work. And `tar -tzvf` on the tarball shows the `app-1.0.0/` prefix on every entry, with the same `root/root` ownership and the same single timestamp as the raw archive, because it is the same archive with a prefix.

## Checksums, and what they are for

```console runnable
$ (cd dist && sha256sum -c SHA256SUMS); echo "check exit status $?"
app: OK
app-1.0.0.tar.gz: OK
check exit status 0

$ cp dist/SHA256SUMS /var/tmp/sums-a.txt

$ VERSION=1.0.0 sh tools/build.sh HEAD | tail -n 2
b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ diff /var/tmp/sums-a.txt dist/SHA256SUMS; echo "diff exit status $?"
diff exit status 0
```

`sha256sum -c SHA256SUMS` re-reads each named file, hashes it, compares, prints `OK` per line and exits zero. That is the entire interface, and it is the reason the file exists: a release ships with it so that whoever downloads the files can ask the same question without trusting the connection they arrived over.

Then the build runs again, and the two hashes are the same as before — `diff` prints nothing and exits 0. Nothing in the build depends on when it ran, because nothing in the build read anything but the commit.

That claim is worth attacking properly, so attack it with a dirty tree.

```console runnable
$ printf "echo \"a line nobody committed\"\n" >> src/run.sh

$ git status --short
 M src/run.sh

$ VERSION=1.0.0 sh tools/build.sh HEAD | tail -n 2
b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ diff /var/tmp/sums-a.txt dist/SHA256SUMS; echo "diff exit status $?"
diff exit status 0

$ grep -n "nobody committed" dist/app; echo "grep exit status $?"
grep exit status 1

$ grep -n "nobody committed" src/run.sh
18:echo "a line nobody committed"

$ docker build -q --provenance=false -t app:tree . > /dev/null 2>&1; echo "build exit status $?"
build exit status 0

$ docker run --rm app:tree
kv 0.0.0
built from unknown
a line nobody committed

$ git checkout -- src/run.sh
```

`src/run.sh` is modified; `git status --short` says so. `build.sh` runs again, and the checksums are *identical* to the ones from before the edit. `grep -n "nobody committed" dist/app` prints nothing and exits 1 — the line is not in the artifact — while the same grep against `src/run.sh` finds it at line 18. The edit exists; it simply is not part of any commit, so it is not part of any build.

The contrast is the last two commands. `docker build .` with no revision and no archive — the ordinary thing, the thing almost every project does — builds from the working directory, and the image it produces prints `kv 0.0.0`, `built from unknown`, and then `a line nobody committed`. Three failures in three lines: it does not know its version, it does not know its commit, and it contains code that exists only on this machine. An image like that cannot be rebuilt by anyone, including the person who built it, five minutes later.

## The image

```console runnable
$ cat tools/image.sh
#!/bin/sh
# image.sh — the image for a commit, built from that commit's archive
set -e
rev=${1:?image.sh needs a commit}
v=${VERSION:?image.sh needs VERSION in the environment}
c=$(git rev-parse --verify --quiet "$rev^{commit}") || {
	echo "image: $rev is not a commit in this repository" >&2
	exit 1
}
mkdir -p dist
git archive --format=tar "$c" | docker build \
	--build-arg VERSION="$v" \
	--build-arg REVISION="$c" \
	--provenance=false \
	-t "app:$v" - > dist/image.log 2>&1 || {
	tail -n 5 dist/image.log >&2
	exit 1
}
printf 'image: app:%s %s\n' "$v" "$(docker image inspect "app:$v" --format '{{.Id}}')"

$ cat Dockerfile
FROM alpine:3.22
ARG VERSION=0.0.0
ARG REVISION=unknown
LABEL org.opencontainers.image.version=$VERSION
LABEL org.opencontainers.image.revision=$REVISION
ENV VERSION=$VERSION
ENV REVISION=$REVISION
COPY src/ /app/
ENTRYPOINT ["/bin/sh", "/app/run.sh"]
```

`image.sh` is `build.sh`'s argument handling again, and then one pipeline: the commit's archive on standard input, `docker build` reading its context from `-`, and the commit and version handed in as build arguments. A build context on standard input is the same mechanism a `.tar.gz` URL uses; what makes it useful here is that the tar stream is `git archive`'s, so the context is exactly a commit and nothing else — no `.git`, no editor backups, no ignored output, nothing that a `.dockerignore` has to remember to exclude.

The `Dockerfile` turns those two arguments into three things. `LABEL org.opencontainers.image.version` and `LABEL org.opencontainers.image.revision` are the standard annotation names from the OCI spec, so any tool that reads image metadata knows where to look for them; `ENV` puts the same values in the environment the program reads at run time. The `COPY src/ /app/` and the `ENTRYPOINT` are ordinary.

`--provenance=false` is in there and it is not decoration. We come back to it in a moment.

```console runnable
$ VERSION=1.0.0 sh tools/image.sh HEAD
image: app:1.0.0 sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ docker image inspect app:1.0.0 --format "{{json .Config.Labels}}"
{"org.opencontainers.image.revision":"81666c80faa20bbca60368420ce835067ac1b583","org.opencontainers.image.version":"1.0.0"}

$ docker run --rm app:1.0.0
kv 1.0.0
built from 81666c80faa20bbca60368420ce835067ac1b583

$ seq 3 | docker run --rm -i app:1.0.0 count
3 records
```

The image id is `sha256:…`, the labels are both present, and running the image prints the version and the commit — the same two lines the bundle printed, from the same source, by a different route. `seq 3 | docker run --rm -i app:1.0.0 count` shows the entrypoint takes arguments and standard input like any other program.

That label is the whole provenance story for an image, and it is worth being precise about what it is worth. It says what the builder believed. It is not proof: anyone can build an image with any revision label, and the label is just a string in the config. What makes it useful here is that it was not typed — it came from `git rev-parse` in the same script that produced the build context — and what would make it *checkable* is a signature over the pair, which is [[signing-and-releases]]. [[testing-in-pipelines]] built the same kind of claim for test results and ran into the same limit at the end.

## What is reproducible, and what is not

Run the same build twice and ask whether you get the same image.

```console runnable
$ VERSION=1.0.0 sh tools/image.sh HEAD
image: app:1.0.0 sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ C=$(git rev-parse HEAD); echo $C
81666c80faa20bbca60368420ce835067ac1b583

$ for t in a b; do git archive --format=tar HEAD | docker build --no-cache --provenance=false --build-arg VERSION=1.0.0 --build-arg REVISION=$C -t app:nc-$t - > /dev/null 2>&1; docker image inspect app:nc-$t --format "nc-$t {{.Id}} created={{.Created}}"; done
nc-a sha256:ac1833cb8c3d683d3acbc91207ffadf06dd42a487042c7ed2904085bd7f0e282 created=2026-10-21T14:33:42.557476423Z
nc-b sha256:8a4b534f987ebce43bdde5db14bc2e785103d855165910bd9062eb17d63f51ee created=2026-10-21T14:33:42.687209298Z

$ docker image inspect app:nc-a app:nc-b --format "{{.RootFS.Layers}}"
[sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500 sha256:9a58e8058f039c7cc09887f8bf4f02bac6d888e787c84a4d24687029bf252ba5]
[sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500 sha256:9a58e8058f039c7cc09887f8bf4f02bac6d888e787c84a4d24687029bf252ba5]

$ for t in c d; do SOURCE_DATE_EPOCH=1767225600 sh -c "git archive --format=tar HEAD | docker build --no-cache --provenance=false --build-arg VERSION=1.0.0 --build-arg REVISION=$C -t app:nc-$t -" > /dev/null 2>&1; docker image inspect app:nc-$t --format "nc-$t {{.Id}} created={{.Created}}"; done
nc-c sha256:7ccd0ae2a90a10d72fc949f57b97d24e59ce34130d57c07233efd8458189a520 created=2026-01-01T00:00:00Z
nc-d sha256:7ccd0ae2a90a10d72fc949f57b97d24e59ce34130d57c07233efd8458189a520 created=2026-01-01T00:00:00Z
```

Three answers, and they are different answers.

Run `image.sh` again with nothing changed and the id is identical — `sha256:4e4dc361…` both times. That is the build cache: the context is the same bytes, the arguments are the same, so BuildKit returns the result it already has, including its config. Nothing was rebuilt.

Force the work with `--no-cache` and the two builds differ: `nc-a` and `nc-b` have different ids. But `docker image inspect app:nc-a app:nc-b --format "{{.RootFS.Layers}}"` prints the *same two layer digests* for both. The content is identical. What differs is one field in the image config — `created`, `2026-10-21T14:33:…` against a time a fraction of a second later — and because the image id is the hash of the config, a different timestamp is a different id.

So pin the clock. `SOURCE_DATE_EPOCH=1767225600` is the reproducible-builds convention for "pretend it is this second", and BuildKit honours it: both builds report `created=2026-01-01T00:00:00Z`, and both report the same id, `sha256:ed6c…`. Two builds, two different moments, one image.

`--provenance=false` is the other half of that, and without it this does not work. By default BuildKit attaches a provenance attestation to what it builds — a record of how the build ran — and publishes the result as an OCI *index* holding two manifests: the image for your platform, and a second manifest whose platform is `unknown/unknown` carrying the attestation. That attestation describes the build, so it contains things like start and end times, which change every run, which changes the index digest even when the image inside it is byte for byte the same. Turning it off is not a way of hiding anything; the useful provenance here is the label and the record, both derived from the commit. A pipeline that wants real attestations wants them signed, which is again [[signing-and-releases]].

The honest summary: the archive and the files built from it are reproducible without any special effort, because Git gave us a fixed input. The image is reproducible only if you ask for it, and asking takes two flags.

## The registry

```console runnable
$ docker ps --format "{{.Names}} {{.Image}} {{.Ports}}"
reg registry:3 127.0.0.1:5000->5000/tcp

$ curl -s http://127.0.0.1:5000/v2/_catalog; echo
{"repositories":[]}


$ cat tools/publish.sh
#!/bin/sh
# publish.sh — the image into a registry, and the digest the registry gave it
set -e
v=${VERSION:?publish.sh needs VERSION in the environment}
reg=${REGISTRY:-127.0.0.1:5000}
docker tag "app:$v" "$reg/app:$v"
docker push "$reg/app:$v" > dist/push.log 2>&1 || {
	tail -n 3 dist/push.log >&2
	exit 1
}
d=$(sed -n 's/.*digest: \(sha256:[0-9a-f]*\).*/\1/p' dist/push.log | tail -n 1)
printf '%s\n' "$d" > dist/image-digest.txt
printf 'publish: %s/app:%s %s\n' "$reg" "$v" "$d"

$ VERSION=1.0.0 sh tools/publish.sh
publish: 127.0.0.1:5000/app:1.0.0 sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ cat dist/push.log
The push refers to repository [127.0.0.1:5000/app]
9c19a9c762e0: Pushed
16fc4f52163f: Pushed
1.0.0: digest: sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69 size: 669

$ curl -s http://127.0.0.1:5000/v2/app/tags/list; echo
{"name":"app","tags":["1.0.0"]}
```

The lab has a registry running on the loopback interface — `registry:3`, published on `127.0.0.1:5000` only, so nothing outside this machine can reach it — and its catalogue is empty. The same pattern the Docker course used, for the same reason: a real registry speaking the real protocol, with no account anywhere.

`publish.sh` does three things. It tags the local image with the registry's address, which is how the daemon knows where a push should go; it pushes, keeping the output in `dist/push.log`; and it reads the digest back out of that log with `sed`, writing it to `dist/image-digest.txt`. The log is worth seeing in full, because the last line is the only place the push tells you what it did: `1.0.0: digest: sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69 size: 669`. Two blobs were uploaded — the Alpine base layer and ours — and the tag `1.0.0` now exists in the repository `app`.

## What a digest is

The push printed a digest. So does everything else.

```console runnable
$ crane digest --insecure 127.0.0.1:5000/app:1.0.0
sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ skopeo inspect --tls-verify=false --format "{{.Digest}}" docker://127.0.0.1:5000/app:1.0.0
sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ curl -s -D - -o /dev/null -H "Accept: application/vnd.oci.image.manifest.v1+json" http://127.0.0.1:5000/v2/app/manifests/1.0.0 | grep -i -E "docker-content-digest|content-type"
Content-Type: application/vnd.oci.image.manifest.v1+json
Docker-Content-Digest: sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ curl -s -H "Accept: application/vnd.oci.image.manifest.v1+json" http://127.0.0.1:5000/v2/app/manifests/1.0.0 | sha256sum
4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69  -

$ crane manifest --insecure 127.0.0.1:5000/app:1.0.0 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:7c4dbd79195b5c8f040648da3d3486825454517568020e1740826d2e2748dda0",
    "size": 2139
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
      "size": 4123084
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:9c19a9c762e0002691209f5983abbff77bf30b4090500460385a396d4e29f1ac",
      "size": 451
    }
  ]
}

$ docker image inspect app:1.0.0 --format "{{.Id}}"
sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69

$ docker image inspect 127.0.0.1:5000/app:1.0.0 --format "{{index .RepoDigests 0}}"
127.0.0.1:5000/app@sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69
```

`crane digest`, `skopeo inspect`, the registry's own `Docker-Content-Digest` header, and `curl` piped into `sha256sum` all answer `sha256:4e4dc361…`. The last one is the definition and the other three are conveniences: an image digest is the SHA-256 of the manifest's bytes, exactly as the registry stores and serves them. Nothing more mysterious than that. Hash the response body of a manifest request and you have computed the digest yourself.

And the manifest is the small JSON document `crane manifest` prints: a media type, a config descriptor — `sha256:0310916a…`, 2139 bytes — and a list of layer descriptors with their own digests and sizes, `4123084` bytes for the Alpine base and `451` for ours. Every one of those is a hash of content. Change a byte in a layer and its digest changes, which changes the manifest, which changes the digest of the manifest. That chain is why a digest identifies an image completely, and why it cannot be forged without being noticed.

Two more lines close the loop. `docker image inspect app:1.0.0 --format "{{.Id}}"` prints the same `sha256:4e4dc361…` the registry reported — on this engine, with the containerd image store, the local image id *is* the digest of the manifest it would push. And `RepoDigests` on the registry-tagged image holds `127.0.0.1:5000/app@sha256:4e4dc361…`, the fully qualified name by which that exact image can be fetched again.

## The record

```console runnable
$ cat tools/record.sh
#!/bin/sh
# record.sh — what this release is, written down in terms anyone can re-derive
set -e
v=${VERSION:?record.sh needs VERSION in the environment}
[ -f dist/commit.txt ] || {
	echo "record: no dist/commit.txt; refusing to describe files it cannot attribute" >&2
	exit 1
}
c=$(cat dist/commit.txt)
( cd dist && sha256sum -c SHA256SUMS > /dev/null 2>&1 ) || {
	echo "record: the files in dist do not match SHA256SUMS; refusing to describe them" >&2
	exit 1
}
{
	printf 'version %s\n' "$v"
	printf 'commit %s\n' "$c"
	printf 'source %s\n' "$(git rev-parse "$c:src")"
	sed 's/^/file /' dist/SHA256SUMS
	if [ -f dist/image-digest.txt ]; then
		lab=$(docker image inspect "app:$v" --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' 2> /dev/null) || lab=unknown
		printf 'image %s\n' "$(cat dist/image-digest.txt)"
		printf 'label %s\n' "${lab:-unknown}"
	else
		printf 'image none\n'
	fi
} > dist/release.txt
cat dist/release.txt

$ VERSION=1.0.0 sh tools/record.sh
version 1.0.0
commit 81666c80faa20bbca60368420ce835067ac1b583
source 2a7dd04d287a7f84e9edc78e20e6cd74f6d29089
file b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
file bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz
image sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69
label 81666c80faa20bbca60368420ce835067ac1b583

$ cat dist/commit.txt
81666c80faa20bbca60368420ce835067ac1b583

$ cp dist/release.txt ../release-1.0.0.txt

$ git rev-parse HEAD:src
2a7dd04d287a7f84e9edc78e20e6cd74f6d29089

$ sha256sum dist/app
b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  dist/app
```

`record.sh` writes down what the release is, and the rule it follows is that every line must be re-derivable by someone who has the repository and the files.

It takes the commit from `dist/commit.txt` — not from `HEAD` — and refuses to run if that file is missing, because a record about files it cannot attribute is worse than no record. It verifies the checksums before writing anything. Then it prints: the version; the commit; `source`, the id of the *tree* `src` in that commit, so the record pins the sources and not just the commit that happens to contain them; the two file lines, straight from `SHA256SUMS`; the image digest, read from `dist/image-digest.txt`; and the revision label read back off the local image.

Check two of those lines by hand and the point lands. `git rev-parse HEAD:src` prints `2a7dd04d287a7f84e9edc78e20e6cd74f6d29089`, which is the `source` line. `sha256sum dist/app` prints the same hash as the `file` line. [[index-and-tree-plumbing]] is where tree ids come from, and [[testing-in-pipelines]] built a record of the same shape for test results and attached it to the commit with a note; here it is a file beside the artifacts, because it describes the artifacts.

The record is copied out of `dist` before the next run, because `build.sh` deletes `dist` wholesale.

## The same thing, as a pipeline

Nothing above needed a pipeline. The pipeline exists so that the sequence is written down and nobody has to remember it.

```console runnable
$ act push -W .github/workflows/release.yml -P self-hosted=-self-hosted --env REPO="$PWD" --job build
time="2026-10-21T14:33:43Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
[release/build] ⭐ Run Set up job
[release/build]   ✅  Success - Set up job
[release/build] ⭐ Run Main the files this commit makes
[release/build]   | build: app 1.0.0 from 81666c80faa2
[release/build]   | b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
[release/build]   | bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz
[release/build]   ✅  Success - Main the files this commit makes [13.16175ms]
[release/build] ⭐ Run Main the image this commit makes
[release/build]   | image: app:1.0.0 sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f
[release/build]   ✅  Success - Main the image this commit makes [105.537208ms]
[release/build] ⭐ Run Complete job
[release/build] Cleaning up container for job build
[release/build]   ✅  Success - Complete job
[release/build] 🏁  Job succeeded

$ act push -W .github/workflows/release.yml -P self-hosted=-self-hosted --env REPO="$PWD" 2>&1 | tail -n 22
[release/build] ⭐ Run Complete job
[release/build] Cleaning up container for job build
[release/build]   ✅  Success - Complete job
[release/build] 🏁  Job succeeded
[release/publish] ⭐ Run Set up job
[release/publish]   ✅  Success - Set up job
[release/publish] ⭐ Run Main into the registry
[release/publish]   | publish: 127.0.0.1:5000/app:1.0.0 sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f
[release/publish]   ✅  Success - Main into the registry [60.613542ms]
[release/publish] ⭐ Run Main what went out
[release/publish]   | version 1.0.0
[release/publish]   | commit 81666c80faa20bbca60368420ce835067ac1b583
[release/publish]   | source 2a7dd04d287a7f84e9edc78e20e6cd74f6d29089
[release/publish]   | file b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
[release/publish]   | file bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz
[release/publish]   | image sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f
[release/publish]   | label 81666c80faa20bbca60368420ce835067ac1b583
[release/publish]   ✅  Success - Main what went out [15.631917ms]
[release/publish] ⭐ Run Complete job
[release/publish] Cleaning up container for job publish
[release/publish]   ✅  Success - Complete job
[release/publish] 🏁  Job succeeded

$ diff ../release-1.0.0.txt dist/release.txt; echo "diff exit status $?"
6c6
< image sha256:4e4dc361cd311290f9471ad09d29cafc0e1d176d21f680a75be3f0f80ed3ff69
---
> image sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f
diff exit status 1
```

`act --job build` runs that one job: two steps, `build.sh` and `image.sh`, with their output in the log. The job's environment has `VERSION` from the workflow's `env` block and `REPO` from the `--env` on the command line, which is how a machine job finds the repository — a machine job starts in an empty working directory of the runner's own, so the path has to be handed in, exactly as in [[testing-in-pipelines]].

Then the whole workflow. `publish` runs after `build` because it says `needs: build`, and the last twenty-two lines show it pushing and then printing the record — version, commit, source, two files, image, label. Because both jobs run on the machine and in the same directory, `publish` can read what `build` left in `dist`. That is convenient here and a trap in general: on hosted runners each job gets a clean machine, and files move between jobs only as uploaded artifacts, which is why [[ci-fundamentals]] spends a lesson on the difference.

The last command is the interesting one. `diff` against the record kept from the manual run reports *one* line changed: the image digest. Version, commit, source tree and both file checksums are identical, because they are functions of the commit. The image digest is not, because that build did not pin its clock — the same finding as the `twice` block, arriving on its own in a real pipeline.

## A tag is not an identity

```console runnable
$ D1=$(crane digest --insecure 127.0.0.1:5000/app:1.0.0); echo $D1
sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f

$ printf "echo \"and one more line\"\n" >> src/run.sh

$ git commit -q -am "one more line"; git log --oneline
b552542 one more line
81666c8 the tool, and the tools that release it

$ VERSION=1.0.1 sh tools/build.sh HEAD
build: app 1.0.1 from b55254291518
adeb82dc64dceab8500d1b08348f48a03a5082ea05f4a35924b022ae1b191326  app
b8deea3f47a8cc9434284922e3d58e78182d1d063ba0335a120a8deb0e6f6129  app-1.0.1.tar.gz

$ VERSION=1.0.1 sh tools/image.sh HEAD
image: app:1.0.1 sha256:dd9b59f03219c3441e5572fd5bac62bffac2e81ecbd8d25072d589139379a90c

$ VERSION=1.0.1 sh tools/publish.sh
publish: 127.0.0.1:5000/app:1.0.1 sha256:dd9b59f03219c3441e5572fd5bac62bffac2e81ecbd8d25072d589139379a90c

$ curl -s http://127.0.0.1:5000/v2/app/tags/list; echo
{"name":"app","tags":["1.0.0","1.0.1"]}


$ crane digest --insecure 127.0.0.1:5000/app:1.0.0
sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f

$ VERSION=1.0.0 sh tools/image.sh HEAD
image: app:1.0.0 sha256:85578bbc4f51baa93f88237acd5e369c1a6ac15eb61dbf19d48332c9f0fdecde

$ VERSION=1.0.0 sh tools/publish.sh
publish: 127.0.0.1:5000/app:1.0.0 sha256:85578bbc4f51baa93f88237acd5e369c1a6ac15eb61dbf19d48332c9f0fdecde

$ crane digest --insecure 127.0.0.1:5000/app:1.0.0
sha256:85578bbc4f51baa93f88237acd5e369c1a6ac15eb61dbf19d48332c9f0fdecde

$ crane digest --insecure 127.0.0.1:5000/app@$D1
sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f

$ docker image rm -f 127.0.0.1:5000/app:1.0.0 app:1.0.0 > /dev/null; docker pull -q 127.0.0.1:5000/app@$D1
127.0.0.1:5000/app@sha256:1df392c48536bbcf7ce74df6578013abd77433092b7175b59188a57bd491930f

$ docker image inspect 127.0.0.1:5000/app@$D1 --format "{{json .Config.Labels}}"
{"org.opencontainers.image.revision":"81666c80faa20bbca60368420ce835067ac1b583","org.opencontainers.image.version":"1.0.0"}

$ docker run --rm 127.0.0.1:5000/app@$D1
kv 1.0.0
built from 81666c80faa20bbca60368420ce835067ac1b583

$ git log -1 --oneline $(docker image inspect 127.0.0.1:5000/app@$D1 --format "{{index .Config.Labels \"org.opencontainers.image.revision\"}}")
81666c8 the tool, and the tools that release it
```

Keep the digest the tag `1.0.0` resolves to right now in `D1`. Then make a release the ordinary way: a commit, `build.sh`, `image.sh`, `publish.sh` with `VERSION=1.0.1`. The registry's tag list grows to `["1.0.0","1.0.1"]`, and `1.0.0` still resolves to `D1`. Nothing surprising yet.

Now do the thing that happens by accident on every project: build `1.0.0` again, from the *later* commit, and push it to the same tag. The push succeeds. `crane digest` on `127.0.0.1:5000/app:1.0.0` now answers `sha256:…` something else entirely, and the release that everyone has been told to deploy as `app:1.0.0` is not the release that was tested.

What is left is the digest. `crane digest --insecure 127.0.0.1:5000/app@$D1` still answers `D1`: the old manifest was never deleted, only unnamed. Remove the local tags, `docker pull` by that digest, and everything is still there — the labels say `version 1.0.0` and `revision 81666c80…`, running it prints the first commit, and `git log -1` on the label's value lands on `the tool, and the tools that release it`.

So a tag is a mutable pointer in a registry, as a branch is a mutable pointer in a repository; [[refs-and-storage]] is the same idea on the Git side. A digest is content. Everything downstream of a build — a deployment, an approval, a rollback — should carry the digest and treat the tag as a label for humans, and that is why `record.sh` writes the digest down rather than the tag it was pushed under.

## Files that changed after the build

```console runnable
$ printf "# a comment added after the build\n" >> dist/app

$ VERSION=1.0.1 sh tools/record.sh; echo "record exit status $?"
record: the files in dist do not match SHA256SUMS; refusing to describe them
record exit status 1

$ (cd dist && sha256sum -c SHA256SUMS); echo "check exit status $?"
sha256sum: WARNING: 1 computed checksum did NOT match
app: FAILED
app-1.0.1.tar.gz: OK
check exit status 1

$ VERSION=1.0.1 sh tools/build.sh HEAD | tail -n 2
adeb82dc64dceab8500d1b08348f48a03a5082ea05f4a35924b022ae1b191326  app
b8deea3f47a8cc9434284922e3d58e78182d1d063ba0335a120a8deb0e6f6129  app-1.0.1.tar.gz

$ VERSION=1.0.1 sh tools/record.sh
version 1.0.1
commit b55254291518414bd8a169f3b46ccd664689d31b
source 20138b43059f668fe3ec674b0732a8805c449fbd
file adeb82dc64dceab8500d1b08348f48a03a5082ea05f4a35924b022ae1b191326  app
file b8deea3f47a8cc9434284922e3d58e78182d1d063ba0335a120a8deb0e6f6129  app-1.0.1.tar.gz
image none
```

Append one comment line to `dist/app` — the kind of thing a well-meaning script does — and `record.sh` refuses: `the files in dist do not match SHA256SUMS; refusing to describe them`, exit status 1. Asking directly, `sha256sum -c` names which file and how: `app: FAILED`, `app-1.0.1.tar.gz: OK`, a warning line, exit status 1.

This is the modest, real value of a checksum file. It cannot tell you who changed the file or why, and it cannot help at all if whoever changed it also rewrites `SHA256SUMS` — for that you need a signature over the checksum file, which is [[signing-and-releases]]. What it does catch is everything that is not an attack: a partial download, a disk error, a build that half-ran, a script that edited an artifact in place, a file copied from the wrong directory. Most release incidents are in that list.

Rebuilding puts things right, and the new record says `image none`, which is the record being honest: `build.sh` deleted `dist`, so `image-digest.txt` is gone with it, and there is no published image for these files yet. A record that still claimed the old digest would be claiming that a digest describes files it has never seen.

## Where the files live

The image has an address anyone can fetch it from. The tarball and the bundle, so far, live in a directory. The same registry can hold them.

```console runnable
$ (cd dist && oras push --plain-http --artifact-type application/vnd.example.release.v1 127.0.0.1:5000/app-files:1.0.1 app app-1.0.1.tar.gz SHA256SUMS)
Preparing app
Preparing app-1.0.1.tar.gz
Preparing SHA256SUMS
Uploading 0a76f523daf1 SHA256SUMS
Uploading adeb82dc64dc app
Uploading b8deea3f47a8 app-1.0.1.tar.gz
Uploading 44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  b8deea3f47a8 app-1.0.1.tar.gz
Uploaded  0a76f523daf1 SHA256SUMS
Uploaded  44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  adeb82dc64dc app
Uploading ef93c3631682 application/vnd.oci.image.manifest.v1+json
Uploaded  ef93c3631682 application/vnd.oci.image.manifest.v1+json
Pushed [registry] 127.0.0.1:5000/app-files:1.0.1
ArtifactType: application/vnd.example.release.v1
Digest: sha256:ef93c363168269a6680f84a4ceebe13cea9f91c1110377bda7d79cc2ef58e498

$ curl -s http://127.0.0.1:5000/v2/_catalog; echo
{"repositories":["app","app-files"]}


$ oras manifest fetch --plain-http 127.0.0.1:5000/app-files:1.0.1 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.example.release.v1",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar",
      "digest": "sha256:adeb82dc64dceab8500d1b08348f48a03a5082ea05f4a35924b022ae1b191326",
      "size": 555,
      "annotations": {
        "org.opencontainers.image.title": "app"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar",
      "digest": "sha256:b8deea3f47a8cc9434284922e3d58e78182d1d063ba0335a120a8deb0e6f6129",
      "size": 2303,
      "annotations": {
        "org.opencontainers.image.title": "app-1.0.1.tar.gz"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar",
      "digest": "sha256:0a76f523daf19efa7f905c6d66d14e57e6887338056b34a072c3afb72fec28f4",
      "size": 153,
      "annotations": {
        "org.opencontainers.image.title": "SHA256SUMS"
      }
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-10-21T14:33:45Z"
  }
}

$ rm -rf /var/tmp/fetched; mkdir /var/tmp/fetched; cd /var/tmp/fetched

$ oras pull --plain-http 127.0.0.1:5000/app-files:1.0.1
Downloading ef93c3631682 application/vnd.oci.image.manifest.v1+json
Processing  ef93c3631682 application/vnd.oci.image.manifest.v1+json
Downloading 0a76f523daf1 SHA256SUMS
Downloading adeb82dc64dc app
Downloading b8deea3f47a8 app-1.0.1.tar.gz
Downloaded  0a76f523daf1 SHA256SUMS
Downloaded  adeb82dc64dc app
Downloaded  b8deea3f47a8 app-1.0.1.tar.gz
Downloaded  ef93c3631682 application/vnd.oci.image.manifest.v1+json
Pulled [registry] 127.0.0.1:5000/app-files:1.0.1
Digest: sha256:ef93c363168269a6680f84a4ceebe13cea9f91c1110377bda7d79cc2ef58e498

$ ls -l
total 12
-rw-r--r-- 1 learner learner  153 Oct 21 14:33 SHA256SUMS
-rw-r--r-- 1 learner learner  555 Oct 21 14:33 app
-rw-r--r-- 1 learner learner 2303 Oct 21 14:33 app-1.0.1.tar.gz

$ sha256sum -c SHA256SUMS; echo "check exit status $?"
app: OK
app-1.0.1.tar.gz: OK
check exit status 0

$ ./app; echo "run exit status $?"
(eval):1: permission denied: ./app
run exit status 126

$ tar -tzvf app-1.0.1.tar.gz
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.1/
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.1/.github/
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.1/.github/workflows/
-rw-rw-r-- root/root       662 2026-10-21 14:33 app-1.0.1/.github/workflows/release.yml
-rw-rw-r-- root/root        12 2026-10-21 14:33 app-1.0.1/.gitignore
-rw-rw-r-- root/root       252 2026-10-21 14:33 app-1.0.1/Dockerfile
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.1/src/
-rw-rw-r-- root/root       134 2026-10-21 14:33 app-1.0.1/src/report.sh
-rwxrwxr-x root/root       322 2026-10-21 14:33 app-1.0.1/src/run.sh
drwxrwxr-x root/root         0 2026-10-21 14:33 app-1.0.1/tools/
-rwxrwxr-x root/root      1030 2026-10-21 14:33 app-1.0.1/tools/build.sh
-rwxrwxr-x root/root       614 2026-10-21 14:33 app-1.0.1/tools/image.sh
-rwxrwxr-x root/root       485 2026-10-21 14:33 app-1.0.1/tools/publish.sh
-rwxrwxr-x root/root       953 2026-10-21 14:33 app-1.0.1/tools/record.sh

$ chmod +x app && ./app
kv 1.0.1
built from b55254291518414bd8a169f3b46ccd664689d31b
and one more line
```

`oras push` uploads each file as a layer with its name in the `org.opencontainers.image.title` annotation, under an artifact type of our choosing — `application/vnd.example.release.v1` — and gives the result a digest like any other manifest. The registry's catalogue now lists `app` and `app-files`. The manifest `oras manifest fetch` prints is the same shape as the image manifest from earlier: a config descriptor, here the standard empty `{}` with media type `application/vnd.oci.empty.v1+json`, and three layer descriptors whose digests are the sha256 of the files themselves — compare the `app` layer's digest with the `file app` line in the record and they are the same hash.

Pulling into an empty directory brings all three files back, and `sha256sum -c SHA256SUMS` says `OK` for both — the transport is content-addressed end to end, so this is not luck.

Then the one thing that does not survive: `./app` fails with `permission denied` and exit status 126. A layer of this kind carries the file's bytes and its name, and not its mode. The tarball does — `tar -tzvf` shows `-rwxrwxr-x` on `app-1.0.1/src/run.sh` — which is one of several reasons a release ships an archive rather than loose files. For the bundle, one `chmod +x` and it runs, printing the version and commit of the second release.

## Rebuilding a finished release

The last question is the one that matters a month later. The release was published. The code moved on. Can you still make the same bytes?

```console runnable
$ cd /home/learner/lab/delivery/shipping/work

$ git log --oneline; git tag
b552542 one more line
81666c8 the tool, and the tools that release it
v1.0.0

$ VERSION=1.0.0 sh tools/build.sh v0.9.0; echo "build exit status $?"
build: v0.9.0 is not a commit in this repository
build exit status 1

$ VERSION=1.0.0 sh tools/build.sh v1.0.0
build: app 1.0.0 from 81666c80faa2
b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ grep "^file" ../release-1.0.0.txt
file b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
file bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ cat dist/commit.txt
81666c80faa20bbca60368420ce835067ac1b583

$ VERSION=1.0.0 sh tools/record.sh | grep -E "^(version|commit|file)"
version 1.0.0
commit 81666c80faa20bbca60368420ce835067ac1b583
file b687b47db216914e7e2797720fd503796574b126af5f2930a02883568f34eedd  app
file bfcdfe600ac1f474d4772f8c938c6a8724b210fe84e208c1ff46de5aa780f891  app-1.0.0.tar.gz

$ git rev-parse HEAD; git rev-parse v1.0.0^{commit}
b55254291518414bd8a169f3b46ccd664689d31b
81666c80faa20bbca60368420ce835067ac1b583
```

`HEAD` is on `one more line` now, and the tag `v1.0.0` is still on the first commit.

Ask for a revision that does not exist and the build refuses by name: `build: v0.9.0 is not a commit in this repository`, exit status 1. That is `git rev-parse --verify --quiet` doing its job before anything is written.

Ask for the tag that does exist and the build runs — from the tag's commit, `81666c80faa2`, while the checkout stays where it is. The two hashes it prints are the same two hashes the first release recorded, which `grep "^file" ../release-1.0.0.txt` shows side by side: `b687b47db216…` for `app`, `bfcdfe600ac1…` for the tarball. Not similar. Identical. And `dist/commit.txt` holds the tagged commit, so the record is written about that commit — `commit 81666c80faa2…` — even though `git rev-parse HEAD` says `b55254291518…`.

That gap between the two is the whole lesson in two lines of output. The release is a function of a commit. The working directory is where you happen to be standing.

Everything from here builds on it. The next lesson takes the version from the tag instead of from the workflow, so that `v1.0.0` and `1.0.0` cannot disagree. Deployments carry the digest this lesson recorded. Verification re-checks these checksums and the signature over them. All of it assumes what you just did: that the bytes came from a commit, and that you can prove it by making them again.
```task
id: rel-the-files-from-a-commit
title: A release built from a commit, not from the tree
goal: |
  `~/lab/delivery/shipping` holds the lab: a project in `work` whose four tools build, image, publish and record a release, and a registry on `127.0.0.1:5000`. There is a `v1.0.0` tag on the first commit.

  Leave something uncommitted in the working tree, then build the `1.0.0` release from the tag and show that what you built owes nothing to the tree. Append the line `echo "a line nobody committed"` to `src/run.sh` without committing it, build `1.0.0` from `v1.0.0`, and write three files in the lab directory:

  - `ran.txt`: everything the bundle in `dist` prints when it is run with no arguments;
  - `checked.txt`: the output of checking the release's files against `SHA256SUMS`;
  - `from.txt`: the commit the build says it built from, and nothing else on the line.

  `build.sh` needs the version in the environment and the revision as its argument.
hints:
  - '`VERSION=1.0.0 sh tools/build.sh <revision>` — the revision can be a tag, and the script resolves it.'
  - 'The bundle is `dist/app`, and it is executable.'
  - '`sha256sum -c` reads the names in the file relative to the directory it runs in.'
  - 'The build writes the commit it used next to the files, so nothing has to be parsed out of its output.'
checks:
  - name: The tree really is dirty
    run: 'cd /home/learner/lab/delivery/shipping/work && git diff --quiet src/run.sh && echo unchanged || echo modified'
    expect: "modified"
  - name: The line is in the file on disk
    run: 'cd /home/learner/lab/delivery/shipping/work && grep -c "nobody committed" src/run.sh'
    expect: "1"
  - name: And not in the artifact
    run: 'cd /home/learner/lab/delivery/shipping/work && grep -c "nobody committed" dist/app; true'
    expect: "0"
  - name: The build used the tagged commit
    run: 'cd /home/learner/lab/delivery/shipping/work && [ "$(cat ../from.txt)" = "$(git rev-parse v1.0.0^{commit})" ] && echo the-tagged-commit || echo something-else'
    expect: "the-tagged-commit"
  - name: The bundle reports that commit when it runs
    run: 'cd /home/learner/lab/delivery/shipping/work && grep -c "^built from $(git rev-parse v1.0.0^{commit})$" ../ran.txt'
    expect: "1"
  - name: Both files match their checksums
    run: 'cd /home/learner/lab/delivery/shipping && grep -c ": OK$" checked.txt'
    expect: "2"
setup: |
  RELEASE_DIR=/home/learner/lab/delivery/shipping
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/delivery/shipping
  cd $D/work
  echo 'echo "a line nobody committed"' >> src/run.sh
  VERSION=1.0.0 sh tools/build.sh v1.0.0
  ./dist/app > $D/ran.txt
  (cd dist && sha256sum -c SHA256SUMS) > $D/checked.txt
  cp dist/commit.txt $D/from.txt
```
```task
id: rel-the-image-and-its-digest
title: The image, and the digest the registry gave it
goal: |
  `~/lab/delivery/imaging` holds the same lab.

  Build and publish the `1.0.0` image, then write down what the registry answered and prove it is what it claims to be. Build the files and the image for `1.0.0` from `HEAD`, publish it, record the release, and write three files in the lab directory:

  - `digest.txt`: the digest the push reported, on one line, in `sha256:…` form;
  - `manifest.txt`: the SHA-256 of the manifest bytes the registry serves for the tag `1.0.0`, as `sha256sum` prints it;
  - `revision.txt`: the value of the image's `org.opencontainers.image.revision` label, and nothing else on the line.

  The registry speaks plain HTTP on `127.0.0.1:5000`, and a manifest request needs an `Accept` header.
hints:
  - 'The publish step already writes the digest into a file in `dist`.'
  - 'The manifest of a tag is at `/v2/<name>/manifests/<tag>`, and `curl -H "Accept: application/vnd.oci.image.manifest.v1+json"` asks for it.'
  - '`docker image inspect --format "{{index .Config.Labels \"org.opencontainers.image.revision\"}}"` prints one label.'
  - 'A digest is `sha256:` followed by the hex that `sha256sum` prints, so comparing the two means comparing a prefix.'
checks:
  - name: The tag in the registry resolves to the recorded digest
    run: 'cd /home/learner/lab/delivery/imaging && grep -qE "^sha256:[0-9a-f]{64}$" digest.txt && [ "$(cat digest.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.0.0)" ] && echo the-same || echo different'
    expect: "the-same"
  - name: The digest is the hash of the manifest bytes
    run: 'cd /home/learner/lab/delivery/imaging && [ "sha256:$(cut -d" " -f1 manifest.txt)" = "$(cat digest.txt)" ] && echo the-manifest-hash || echo something-else'
    expect: "the-manifest-hash"
  - name: The label names the commit that was built
    run: 'cd /home/learner/lab/delivery/imaging/work && [ "$(cat ../revision.txt)" = "$(git rev-parse HEAD)" ] && echo head || echo elsewhere'
    expect: "head"
  - name: The record carries the same digest
    run: 'cd /home/learner/lab/delivery/imaging && grep -c "^image $(cat digest.txt)$" work/dist/release.txt'
    expect: "1"
  - name: And the image runs
    run: 'cd /home/learner/lab/delivery/imaging && docker run --rm "127.0.0.1:5000/app@$(cat digest.txt)" | head -n 1'
    expect: "kv 1.0.0"
setup: |
  RELEASE_DIR=/home/learner/lab/delivery/imaging
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/delivery/imaging
  cd $D/work
  VERSION=1.0.0 sh tools/build.sh HEAD
  VERSION=1.0.0 sh tools/image.sh HEAD
  VERSION=1.0.0 sh tools/publish.sh
  VERSION=1.0.0 sh tools/record.sh
  cp dist/image-digest.txt $D/digest.txt
  curl -s -H "Accept: application/vnd.oci.image.manifest.v1+json" http://127.0.0.1:5000/v2/app/manifests/1.0.0 | sha256sum > $D/manifest.txt
  docker image inspect app:1.0.0 --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' > $D/revision.txt
```
```task
id: rel-the-tag-that-moved
title: The tag that moved, and the digest that did not
goal: |
  `~/lab/delivery/moving` holds the same lab.

  Publish `1.0.0`, then publish a *different* image under the same tag, and show what survives. Build, image and publish `1.0.0` from `HEAD`; keep the digest; commit a change to `src/run.sh`; build, image and publish `1.0.0` again from the new commit; then write three files in the lab directory:

  - `first.txt`: the digest of the image published first, in `sha256:…` form;
  - `now.txt`: the digest the tag `1.0.0` resolves to after the second publish;
  - `old.txt`: the `org.opencontainers.image.revision` label of the image at the *first* digest, read back from the registry rather than from a local tag.

  The second publish must reuse the tag `1.0.0`, not a new version.
hints:
  - 'Keep the first digest before anything overwrites `dist`: the publish step writes it into a file there.'
  - '`crane digest --insecure <ref>` resolves a tag; an image can also be named `<repo>@<digest>`.'
  - 'Removing the local tags and pulling by digest is the honest way to read an image the registry still has.'
  - 'A commit needs both the change staged and a message: `git commit -am`.'
checks:
  - name: There is a second commit
    run: 'cd /home/learner/lab/delivery/moving/work && git rev-list --count HEAD'
    expect: "2"
  - name: The tag moved
    run: 'cd /home/learner/lab/delivery/moving && [ "$(cat first.txt)" != "$(cat now.txt)" ] && echo it-moved || echo unchanged'
    expect: "it-moved"
  - name: What the tag resolves to now is what the registry says
    run: 'cd /home/learner/lab/delivery/moving && grep -qE "^sha256:[0-9a-f]{64}$" now.txt && [ "$(cat now.txt)" = "$(crane digest --insecure 127.0.0.1:5000/app:1.0.0)" ] && echo agreed || echo stale'
    expect: "agreed"
  - name: The first digest is still served
    run: 'cd /home/learner/lab/delivery/moving && crane digest --insecure "127.0.0.1:5000/app@$(cat first.txt)"'
    match: "^sha256:[0-9a-f]{64}$"
  - name: And the image there is still the first commit
    run: 'cd /home/learner/lab/delivery/moving/work && [ "$(cat ../old.txt)" = "$(git rev-parse HEAD~1)" ] && echo the-first-commit || echo something-else'
    expect: "the-first-commit"
setup: |
  RELEASE_DIR=/home/learner/lab/delivery/moving
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/delivery/moving
  cd $D/work
  VERSION=1.0.0 sh tools/build.sh HEAD
  VERSION=1.0.0 sh tools/image.sh HEAD
  VERSION=1.0.0 sh tools/publish.sh
  cp dist/image-digest.txt $D/first.txt
  echo 'echo "and one more line"' >> src/run.sh
  git commit -qam "one more line"
  VERSION=1.0.0 sh tools/build.sh HEAD
  VERSION=1.0.0 sh tools/image.sh HEAD
  VERSION=1.0.0 sh tools/publish.sh
  crane digest --insecure 127.0.0.1:5000/app:1.0.0 > $D/now.txt
  docker image rm -f 127.0.0.1:5000/app:1.0.0 app:1.0.0 > /dev/null
  docker pull -q "127.0.0.1:5000/app@$(cat $D/first.txt)" > /dev/null
  docker image inspect "127.0.0.1:5000/app@$(cat $D/first.txt)" --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' > $D/old.txt
```
```task
id: rel-the-record-that-refuses
title: The record that refuses
goal: |
  `~/lab/delivery/recording` holds the same lab.

  Run the release through the pipeline, then damage one of its files and see what the record does about it. Run the whole `release` workflow with `act` so that both jobs do their work, then append any line to `dist/app` and try to record again, and finally put the release back the way it was. Write four files in the lab directory:

  - `pipeline.txt`: the whole output of the `act` run;
  - `refused.txt`: what `record.sh` printed when the files no longer matched their checksums;
  - `status.txt`: the exit status of that refusal, and nothing else on the line;
  - `release.txt`: the record of the repaired release, as `record.sh` wrote it.

  Both jobs run on the machine, so the run needs `-P self-hosted=-self-hosted` and the repository path in `REPO`.
hints:
  - 'The workflow is `.github/workflows/release.yml`, and `act push -W <file>` runs it.'
  - 'A machine job starts in a directory of the runner''s own, so the path of the repository has to be handed in with `--env`.'
  - 'The refusal goes to standard error, so redirect it with `2>`.'
  - '`$?` holds the exit status of the command that just finished, and only until the next one runs.'
  - 'Rebuilding writes a fresh `SHA256SUMS` beside fresh files, which is what repairing the release means.'
checks:
  - name: The pipeline ran both jobs
    run: 'cd /home/learner/lab/delivery/recording && grep -c "Job succeeded" pipeline.txt'
    expect: "2"
  - name: The registry has the published tag
    run: 'cd /home/learner/lab/delivery/recording && curl -s http://127.0.0.1:5000/v2/app/tags/list | grep -c "1.0.0"'
    expect: "1"
  - name: The record refused the damaged files
    run: 'cd /home/learner/lab/delivery/recording && grep -c "refusing to describe" refused.txt'
    expect: "1"
  - name: And refused with a non-zero status
    run: 'cd /home/learner/lab/delivery/recording && [ "$(cat status.txt)" = "1" ] && echo refused || echo accepted'
    expect: "refused"
  - name: The repaired release checks out
    run: 'cd /home/learner/lab/delivery/recording/work/dist && sha256sum -c SHA256SUMS | grep -c ": OK$"'
    expect: "2"
  - name: The record names the commit the files came from
    run: 'cd /home/learner/lab/delivery/recording/work && grep -c "^commit $(cat dist/commit.txt)$" ../release.txt'
    expect: "1"
  - name: And the source tree in it
    run: 'cd /home/learner/lab/delivery/recording/work && grep -c "^source $(git rev-parse HEAD:src)$" ../release.txt'
    expect: "1"
setup: |
  RELEASE_DIR=/home/learner/lab/delivery/recording
  @include shared/release-start.sh
solution: |
  D=/home/learner/lab/delivery/recording
  cd $D/work
  act push -W .github/workflows/release.yml -P self-hosted=-self-hosted --env REPO="$PWD" > $D/pipeline.txt 2>&1
  echo "# a comment added after the build" >> dist/app
  VERSION=1.0.0 sh tools/record.sh 2> $D/refused.txt > /dev/null
  echo $? > $D/status.txt
  VERSION=1.0.0 sh tools/build.sh HEAD > /dev/null
  VERSION=1.0.0 sh tools/record.sh > $D/release.txt
```
```quiz
id: rel-why-the-archive
question: "`build.sh` takes its input from `git archive <commit>` and extracts it into a temporary directory, rather than building from the working tree it is already standing in. The tree is usually clean, so what does the archive actually buy?"
options:
  - id: a
    text: "The build's input becomes a function of the commit alone: the same commit gives byte-identical input on any machine at any time, and nothing uncommitted, ignored or left over from an earlier build can reach the artifact"
    correct: true
  - id: b
    text: "It is faster, because `git archive` streams from the object database while reading the working tree would stat every file"
  - id: c
    text: "It is the only way to get the commit id into the build, since a build that reads the working tree has no way to call `git rev-parse`"
  - id: d
    text: "It avoids file locking: building from the working tree would block anyone editing the same files, and the archive gives the build a private copy to hold open"
explanation: |
  "Usually clean" is the problem. A build that reads the working tree is correct exactly as often as the tree happens to be right, and nothing about it tells you which times those were. The archive removes the question: `git archive` walks a tree object whose entries are already sorted and whose content is already fixed, and takes its one timestamp from the commit, so two archives of the same commit are the same bytes anywhere — which the lesson shows twice, once with a clean tree and once with an edit in place that the archive ignores. Everything downstream inherits that property, which is why the two file checksums come out identical across four separate builds and across a month of other work. Answer **b** may even be true on a huge repository, and it is not why the archive is there. Answer **c** is wrong — any build can run `git rev-parse` — and the reason to pass the commit in as a build argument is that the *context* no longer contains a `.git` directory to ask. Answer **d** invents a locking model Git does not have.
```
```quiz
id: rel-what-the-digest-is
question: "`docker push` reported `sha256:4e4dc361…`, and `crane`, `skopeo` and the registry's `Docker-Content-Digest` header all agree. Piping the manifest through `sha256sum` gives the same hex. What is that digest the hash of?"
options:
  - id: a
    text: "The bytes of the image manifest: a small JSON document listing the config's digest and size and each layer's digest and size, so it commits to every byte of the image through that chain"
    correct: true
  - id: b
    text: "The concatenated contents of the image's layers, which is why two images with the same layers always share a digest"
  - id: c
    text: "The image's filesystem after all layers are applied, computed by the daemon when the build finishes"
  - id: d
    text: "The tag plus the repository name plus the push time, signed by the registry so that a tag cannot be reused"
explanation: |
  The digest is the SHA-256 of the manifest's bytes, which is why `curl` piped into `sha256sum` computes it without any image tooling at all. The manifest itself contains only descriptors — a config digest and size, and a digest and size per layer — so it is tiny, and hashing it still commits to the whole image: change a layer and its digest changes, which changes the manifest, which changes the manifest's hash. Answer **b** is the tempting one and the lesson disproves it directly: the two `--no-cache` builds have identical `RootFS.Layers` and different digests, because the config in between them differs by its `created` timestamp. Answer **c** describes something nobody computes; there is no single filesystem hash in the format. Answer **d** has it backwards — the digest is content, not a receipt, and a tag can be reused freely, which is the point of the block where it moves.
```
```quiz
id: rel-tag-versus-digest
question: "An image was published as `app:1.0.0` and tested. Later, someone builds `1.0.0` again from a newer commit and pushes it to the same tag. What is true afterwards?"
options:
  - id: a
    text: "The tag resolves to the new manifest and the old one is still fetchable by its digest, so anything that recorded the digest can still name and pull exactly what was tested"
    correct: true
  - id: b
    text: "The registry rejects the second push, because a tag that already exists is immutable unless it is deleted first"
  - id: c
    text: "The tag still resolves to the first manifest, and the second push created a second manifest that is only reachable by digest"
  - id: d
    text: "Both manifests are deleted and the tag becomes a list, so pulling `app:1.0.0` fetches whichever of the two the registry answers with first"
explanation: |
  A registry tag is a mutable pointer, exactly as a branch is on the Git side: the second push moves it, the first manifest is unnamed rather than removed, and `crane digest` on the old digest still answers, which the lesson shows by removing the local tags and pulling by digest — labels, revision and all still intact. This is the whole argument for recording the digest and for deployments carrying digests rather than tags: a tag is a name people use, and names get reused, usually by someone with a good reason and no idea what was already called that. Answer **b** describes tag immutability, which some registries can be configured to enforce and plain `registry:3` does not. Answer **c** gets the direction wrong — the push would be pointless if it did not move the tag. Answer **d** is not how any registry behaves; nothing is deleted on a push.
```
```quiz
id: rel-what-the-sums-catch
question: "The release ships `SHA256SUMS`, and `record.sh` refuses to write a record when `sha256sum -c` fails. What does that protect against, and what does it not?"
options:
  - id: a
    text: "It catches any change to the files after the build — a truncated copy, a script that edited an artifact in place, a half-finished build — and it catches nothing from someone who can also rewrite `SHA256SUMS`, which needs a signature over the checksum file"
    correct: true
  - id: b
    text: "It proves the files were built from the recorded commit, because the checksums were computed from the commit's archive rather than from the files on disk"
  - id: c
    text: "It protects the image as well, since the image digest in the record is one of the lines `sha256sum -c` verifies"
  - id: d
    text: "It makes the release tamper-proof, because an attacker who changes a file cannot produce another file with the same SHA-256"
explanation: |
  A checksum file answers one question — are these the bytes that were there when the sums were written — and the honest reading of it is that most release incidents are accidents, and accidents is what it catches: the truncated download, the half-run build, the well-meaning script that appended a line to `dist/app`, which is the failure the lesson stages. What it cannot do is survive anyone who can write to the directory, because they can recompute `SHA256SUMS` too; closing that needs a signature over the checksum file, and that is the next thing a release pipeline adds. Answer **b** claims more than the file says: the sums were computed from the files in `dist`, and what ties those files to a commit is that the build read nothing else — a property of the build, not of the checksums. Answer **c** confuses the two halves of the record; `sha256sum -c` reads the lines in `SHA256SUMS`, which name two files and no image. Answer **d** is true about SHA-256 and irrelevant: nobody needs a collision when they can edit both files.
```
