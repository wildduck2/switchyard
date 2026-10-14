---
id: build-context-and-dockerignore
title: Build context and .dockerignore
summary: "Every build starts by sending files to the builder. Watch a 30 MB context shrink to 568 bytes, test every .dockerignore rule against real files (root-only stars, **, ?, slashes, comments, ! exceptions in both orders, the ignored dot), read the parser's source, give a Dockerfile its own ignore file, and build from a tarball on stdin, a Git repository by branch, tag, folder and commit, a remote archive and a Dockerfile at a URL."
minutes: 30
objectives:
  - Explain what the build context is, what the builder receives from it, and how `COPY . .` puts every file in a layer
  - Write `.dockerignore` patterns with `*`, `**`, `?` and `!` exceptions, and predict which line wins for a file
  - Know how each line is cleaned before matching, and that `.` is ignored and the Dockerfile is still sent
  - Give a Dockerfile its own ignore file, which replaces the root one
  - Build from a tarball on stdin, a Git URL with a fragment or a query and a checksum, a remote tarball and a remote Dockerfile
sources:
  - title: Build context
    url: https://docs.docker.com/build/concepts/context/
  - title: "Build context: .dockerignore files"
    url: https://docs.docker.com/build/concepts/context/#dockerignore-files
  - title: "Best practices: exclude with .dockerignore"
    url: https://docs.docker.com/build/building/best-practices/#exclude-with-dockerignore
  - title: "Build context: Git repositories"
    url: https://docs.docker.com/build/concepts/context/#git-repositories
  - title: "Build context: empty context"
    url: https://docs.docker.com/build/concepts/context/#empty-context
resources:
  - title: "moby/patternmatcher"
    url: https://github.com/moby/patternmatcher
    kind: tool
    note: "The source of truth for how .dockerignore patterns are matched, including ** and ! exceptions."
  - title: "filepath.Match (Go)"
    url: https://pkg.go.dev/path/filepath#Match
    kind: reference
    note: "The glob rules .dockerignore is built on: what *, ? and character classes match."
  - title: "Build secrets"
    url: https://docs.docker.com/build/building/secrets/
    kind: docs
    note: "If a build really needs a credential, pass it as a secret instead of copying it in. [[buildkit-builds]] covers it."
  - title: "BuildKit: frontend/dockerui/config.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/frontend/dockerui/config.go
    kind: reference
    note: "Where the Dockerfile frontend reads a Dockerfile-specific ignore file, and falls back to the root .dockerignore."
---
## What the builder receives

`docker build` takes one positional argument, **`PATH | URL | -`**, and that argument is the build **context**: "the set of files that your build can access" (from the docs). The docs list what it can be:

- "A relative or absolute path to a local directory"
- "A remote URL of a Git repository, tarball, or plain-text file"
- "A plain-text file or tarball piped to the `docker build` command through standard input"

The builder is a separate program, BuildKit, which may run on another machine. It cannot read your disk; it sees only the files it receives from the context. This lesson builds one project folder with each kind of context and reads what reached the image.

The project, in `~/lab/m04/proj`, is a small app with the usual extras: a 30 MB `node_modules`, a `.git` folder, an `.env` file with a password, a second `.env` file in `config/`, logs, and a few files named for the docs' pattern examples. Its Dockerfile copies the whole context into `/ctx` and lists it:

```console runnable
$ cat Dockerfile; du -sh .; find . -type f | wc -l
FROM busybox
COPY . /ctx
WORKDIR /ctx
CMD ["sh", "-c", "find . -type f | sort"]
29M	.
16
```

- **`29M`**: `du -sh .` reports the folder's size in mebibytes, rounded up. 30,000,000 random bytes are 28.6 MiB, and the other files add a few KB.
- **`16`**: the regular files in the folder, which `find . -type f | wc -l` counted.

```console runnable
$ docker build --progress=plain -t ctx-test . 2>&1 | grep 'transferring context'; docker run --rm ctx-test
#3 transferring context: 2B done
#5 transferring context: 30.01MB 0.0s done
./.env
./.git/HEAD
./Dockerfile
./README-secret.md
./README.md
./config/prod.env
./docs/notes.md
./keep.log
./logs/app.log
./node_modules/big/blob.bin
./somedir/subdir/temporary.txt
./somedir/temporary.txt
./src/index.js
./temp
./tempa
./tempb
```

- **`#3 transferring context: 2B done`**: step `#3` is `[internal] load .dockerignore`. There is no `.dockerignore` yet, and the builder still asks for it; 2 bytes is the size of an empty answer.
- **`#5 transferring context: 30.01MB 0.0s done`**: step `#5` is `[internal] load build context`. `COPY . /ctx` asked for every file, so every byte crossed to the builder, 30.01 MB in decimal megabytes.
- The 16 listed paths are all the files of the folder: the password file **`./.env`**, the history **`./.git/HEAD`**, the logs, and **`./node_modules/big/blob.bin`**.

BuildKit only sends what the Dockerfile asks for. *Your first Dockerfile* sent 35 bytes for a `COPY app.sh .` while a 3 MB file sat next to it. `COPY . .` asks for everything, and everything is then in a layer:

```console runnable
$ docker run --rm ctx-test cat .env; docker image history ctx-test --format '{{.CreatedBy}} {{.Size}}' | sed -n 3p
DB_PASSWORD=labpass
COPY . /ctx # buildkit 30.1MB
```

- **`DB_PASSWORD=labpass`**: anyone with the image can read the file.
- **`COPY . /ctx # buildkit 30.1MB`**: the third row of the history is the `COPY` layer, 30.1 MB, almost all of it `node_modules`.

```diagram build-flow
```

```quiz
id: why-ignore
question: Your project folder contains a 2 GB `data/` directory the image never uses, and the Dockerfile has `COPY . .`. What does it cost if you do not ignore it?
options:
  - text: Nothing, because the app never reads it
    why: "`COPY . .` copies everything the ignore file does not exclude."
  - text: The folder is sent to the builder on every build and copied into the image
    correct: true
  - The build fails
  - Only disk space on the registry
explain: "The builder fetches what `COPY` and `ADD` ask for, and `COPY . .` asks for the whole folder. `.dockerignore` is how you leave `data/` out."
```

## .dockerignore

"You can use a `.dockerignore` file to exclude files or directories from the build context" (from the docs). The file sits at the root of the context, holds one pattern per line, and the builder reads it first, in the step you saw as `load .dockerignore`:

```console runnable
$ cat .dockerignore; docker build --progress=plain -t ctx-test . 2>&1 | grep 'transferring context'; docker run --rm ctx-test
node_modules
.git
*.env
logs/
#3 transferring context: 70B done
#4 transferring context: 568B done
./.dockerignore
./Dockerfile
./README-secret.md
./README.md
./config/prod.env
./docs/notes.md
./keep.log
./somedir/subdir/temporary.txt
./somedir/temporary.txt
./src/index.js
./temp
./tempa
./tempb
```

- **`#3 transferring context: 70B done`**: the ignore file itself. Its 4 lines are 32 bytes, and the rest is the framing around them.
- **`#4 transferring context: 568B done`**: the context went from 30.01 MB to 568 bytes.
- **`node_modules`**, **`.git`**, **`logs/`**: gone, folder and contents. `logs/` with a trailing slash matched the folder `logs` like `logs` would have.
- **`./.dockerignore`**: the ignore file is part of the context too, so `COPY . /ctx` copied it.
- **`./config/prod.env`**: still there. `*.env` excluded `./.env` at the root only.

The last point is the rule that surprises everyone. A pattern is matched against the file's whole path from the root of the context, with Go's `filepath.Match`, where `*` matches "any sequence of non-Separator characters" (from the Go docs). `*.env` matches `.env` but not `config/prod.env`, because `*` stops at the `/`. "Beyond Go's `filepath.Match` rules, Docker also supports a special wildcard string `**` that matches any number of directories (including zero)" (from the docs):

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null && docker run --rm ctx-test | grep -c env
node_modules
.git
**/*.env
logs/
WARNING: current commit information was not captured by the build: failed to read current commit information with git rev-parse --is-inside-work-tree
0
```

- **`0`**: no path in the image ends in `env` any more. `**/*.env` matched `.env`, where `**` stood for zero folders, and `config/prod.env`, where it stood for one.
- **`WARNING: current commit information was not captured by the build`**: this line comes from Buildx, not from the ignore file. Before every build, Buildx runs Git in the context folder to record the commit and the remote in the image's provenance, as `vcs:revision` and `vcs:source`. The project has a `.git` folder, but a fake one that holds only `HEAD`, so Git found no repository and Buildx printed the warning. The build itself is not affected. The other builds in this lesson send stderr to `/dev/null` and do not show it.

The warning's text is in Buildx's source (from the source, `build/git.go`):

```go
	if !gitc.IsInsideWorkTree(ctx) {
		if st, err := os.Stat(path.Join(wd, ".git")); err == nil && st.IsDir() {
			return nil, errors.New("failed to read current commit information with git rev-parse --is-inside-work-tree")
		}
		return nil, nil
	}
```

`BUILDX_GIT_INFO=0` turns this recording off, and *Configuring Buildx with environment variables* in [[buildkit-builds]] shows what it adds in a real repository.

```quiz
id: star-depth
question: "`.dockerignore` contains `*.log`. Which file is still sent to the builder?"
options:
  - "`debug.log`"
  - text: "`logs/debug.log`"
    correct: true
  - "`app.log`"
  - None of them
explain: A single `*` does not match across folders. Use `**/*.log` for every depth.
```

### How each line is read

Before matching, every line goes through a few steps. "The root of the context is considered to be both the working and the root directory", so "the patterns `/foo/bar` and `foo/bar` both exclude a file or directory named `bar` in the `foo` subdirectory" (from the docs). The four spellings of one folder:

```console runnable
$ for p in /somedir/subdir/ /somedir/subdir somedir/subdir/ somedir/subdir; do echo "$p" > .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && printf '%-18s %s\n' "$p" "$(docker run --rm ctx-test | grep -c subdir)"; done
/somedir/subdir/   0
/somedir/subdir    0
somedir/subdir/    0
somedir/subdir     0
```

Each line shows a pattern and how many paths in the image still contain `subdir`. All four gave **`0`**: a leading and a trailing slash change nothing.

The parser is a short function in `moby/patternmatcher`, which BuildKit uses (from the source, `ignorefile/ignorefile.go`):

```go
		// Lines starting with # (comments) are ignored before processing
		if strings.HasPrefix(pattern, "#") {
			continue
		}
		pattern = strings.TrimSpace(pattern)
		if pattern == "" {
			continue
		}
		// normalize absolute paths to paths relative to the context
		// (taking care of '!' prefix)
		invert := pattern[0] == '!'
		if invert {
			pattern = strings.TrimSpace(pattern[1:])
		}
		if len(pattern) > 0 {
			pattern = filepath.Clean(pattern)
			pattern = filepath.ToSlash(pattern)
			if len(pattern) > 1 && pattern[0] == '/' {
				pattern = pattern[1:]
			}
		}
		if invert {
			pattern = "!" + pattern
		}

		excludes = append(excludes, pattern)
```

In order, for each line:

1. A line starting with `#` is a comment and is skipped. The check runs before any trimming, so it is a comment only when `#` is the very first character.
2. `strings.TrimSpace` removes spaces at both ends, and a line left empty is skipped.
3. A leading `!` is taken off and remembered.
4. `filepath.Clean` gives "the shortest path name equivalent to path by purely lexical processing" (from the Go docs): it removes `.` and resolves `..`.
5. A leading `/` is removed.

A file that uses every step:

```console runnable
$ cat -e .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -cE 'README.md|node_modules|.git/'
#/this/is/a/comment$
/README.md$
  node_modules  $
$
./logs/../.git$
0
```

`cat -e` marks each line's end with `$`, which shows the spaces and the empty line:

- **`#/this/is/a/comment$`**: the docs' comment example, skipped.
- **`/README.md$`**: the slash is removed, and the pattern is `README.md`.
- **`  node_modules  $`**: trimmed to `node_modules`.
- **`$`**: empty, skipped.
- **`./logs/../.git$`**: cleaned to `.git`.
- **`0`**: none of `README.md`, `node_modules` or `.git/` reached the image, so all three patterns worked.

One pattern is a special case. "For historical reasons, the pattern `.` is ignored" (from the docs):

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | wc -l
.
17
```

**`17`**: the 16 files of the project and the `.dockerignore` itself. A file holding only `.` excluded nothing. It does not mean "exclude everything"; `*` and `**` do that.

### The docs' matching example

The docs explain matching with this file, and the project has a file for each line:

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'temp'
# comment
*/temp*
*/*/temp*
temp?
node_modules
./temp
```

Of the five paths with `temp` in their name, only **`./temp`** is left:

| Line | What it removed |
| --- | --- |
| `# comment` | nothing, it is a comment |
| `*/temp*` | `somedir/temporary.txt`: a name starting with `temp`, one folder below the root |
| `*/*/temp*` | `somedir/subdir/temporary.txt`: the same, two folders below |
| `temp?` | `tempa` and `tempb` at the root: `?` is exactly one character |

`temp` stays, because `temp?` needs one more character and none of the other lines reach the root.

### Exceptions with !

"You can prepend lines with a `!` (exclamation mark) to make exceptions to exclusions" (from the docs). The project has three Markdown files: `README.md` and `README-secret.md` at the root, and `docs/notes.md`.

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'md$'
*.md
!README.md
node_modules
./README.md
./docs/notes.md
```

- **`./README.md`**: excluded by `*.md`, then brought back by `!README.md`.
- **`./docs/notes.md`**: never excluded, because `*.md` covers the root only. "Note that markdown files under subdirectories are still included" (from the docs).
- `README-secret.md` is gone: `*.md` matched it, and the exception does not.

The order of the lines matters: "the last line of the `.dockerignore` that matches a particular file determines whether it's included or excluded" (from the docs). The docs' two examples:

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'md$'
*.md
!README*.md
README-secret.md
node_modules
./README.md
./docs/notes.md
```

For `README-secret.md`, three lines match, and the last one, `README-secret.md`, excludes it. `README.md` is matched last by `!README*.md`, and stays.

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'md$'
*.md
README-secret.md
!README*.md
node_modules
./README-secret.md
./README.md
./docs/notes.md
```

The same three lines in another order. For `README-secret.md` the last matching line is now `!README*.md`, so **`./README-secret.md`** is back: "The middle line has no effect because `!README*.md` matches `README-secret.md` and comes last" (from the docs).

### The Dockerfile and .dockerignore

"You can use the `.dockerignore` file to exclude the `Dockerfile` and `.dockerignore` files. These files are still sent to the builder as they're needed for running the build. But you can't copy the files into the image using `ADD`, `COPY`, or bind mounts" (from the docs):

```console runnable
$ cat .dockerignore; docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'Dockerfile|dockerignore' | wc -l
node_modules
Dockerfile
.dockerignore
0
```

**`0`**: the build worked, so the builder read the Dockerfile, and neither file is in `/ctx`.

## One ignore file per Dockerfile

A project with several Dockerfiles often needs a different context for each: a test image needs the tests, the production image does not. "When you run a build command, the build client looks for a file named `.dockerignore` in the root directory of the context", and "Dockerfile-specific ignore-files take precedence over the `.dockerignore` file at the root of the build context if both exist" (from the docs). Such a file sits next to its Dockerfile, named after it with `.dockerignore` added: `build.Dockerfile` reads `build.Dockerfile.dockerignore`.

The project now has both. The root file excludes `README.md` and `node_modules`; the one next to `docker/build.Dockerfile` excludes `src`, `node_modules` and every `.env` file:

```console runnable
$ cat .dockerignore; cat docker/build.Dockerfile.dockerignore; docker build -q -f docker/build.Dockerfile -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'README.md|src/|env$'
README.md
node_modules
src
node_modules
**/*.env
./README.md
```

The first two lines are the root `.dockerignore`, the next three the Dockerfile-specific one. With `-f docker/build.Dockerfile`, **`./README.md`** is in the image and `src/` and the `.env` files are not: only the specific file was used. The two files are not merged.

The reason is in BuildKit's Dockerfile frontend. Right after it reads the Dockerfile, it asks for the same name with `.dockerignore` added, from the folder the Dockerfile came from (from the source, `frontend/dockerui/config.go`):

```go
	dt, err = ref.ReadFile(ctx, client.ReadRequest{
		Filename: bctx.filename + ".dockerignore",
	})
	if err == nil {
		bc.dockerignore = dt
		bc.dockerignoreName = bctx.filename + ".dockerignore"
	}
```

Only when that read fails does the frontend run the step `[internal] load .dockerignore` and read the root file, which is why the specific file replaces the root one instead of adding to it.

```console runnable
$ docker build -q -t ctx-test . >/dev/null 2>&1 && docker run --rm ctx-test | grep -E 'README.md|src/|env$'
./.env
./config/prod.env
./src/index.js
```

The default `Dockerfile` has no ignore file of its own, so the root one applies: `README.md` is out, and **`./.env`**, **`./config/prod.env`** and **`./src/index.js`** are in.

```tip Copy what you need, not everything
`.dockerignore` is the safety net. The first line of defense is to `COPY` specific files and folders, such as `COPY package.json package-lock.json ./` and `COPY src/ ./src/`, instead of `COPY . .`. It is also the key to good caching, in the next lesson.
```

```command
id: ignore-all-env
question: Write the `.dockerignore` line that excludes every file ending in `.env`, in any folder of the context.
accept:
  - "**/*.env"
pattern: '^\*\*/\*\.env$'
```

## A tarball on standard input

`-` as the context reads standard input. A Dockerfile on stdin gives a build with no files at all, as *Your first Dockerfile* showed. A tar archive on stdin is a whole context: "When you pipe a tarball to the build command, the build uses the contents of the tarball as a filesystem context" (from the docs). `node_modules` and the ignore file are deleted first, and a `test.Dockerfile` is added that lists `/ctx`:

```console runnable
$ tar czf /home/learner/lab/m04/foo.tar.gz . && tar tzf /home/learner/lab/m04/foo.tar.gz | head -4; docker build -q -t tarctx - < /home/learner/lab/m04/foo.tar.gz >/dev/null && docker run --rm tarctx | head -3
./
./tempa
./docs/
./docs/notes.md
./.env
./.git/HEAD
./Dockerfile
```

- **`tar czf … .`**: a gzip-compressed archive of the folder. `tar tzf` lists it: **`./`**, **`./tempa`**, **`./docs/`**, in the order the files were found on disk.
- **`docker build -q -t tarctx - < foo.tar.gz`**: the archive was unpacked as the context, and its `Dockerfile`, at the root of the archive, was used. The image lists the same files as before.

"You can use the `--file` flag to specify the name and location of the Dockerfile relative to the root of the tarball" (from the docs):

```console runnable
$ docker build -q --file test.Dockerfile -t tarctx - < /home/learner/lab/m04/foo.tar.gz >/dev/null && docker run --rm tarctx | tr '\n' ' '; echo
.env .git Dockerfile README-secret.md README.md config docs keep.log logs somedir src temp tempa tempb test.Dockerfile
```

The image ran `test.Dockerfile`'s command, `ls -A /ctx`, which printed the context's top level on one line: **`test.Dockerfile`** is the last entry.

## A Git repository

"When you pass a URL pointing to the location of a Git repository as an argument to `docker build`, the builder uses the repository as the build context" (from the docs). The builder runs Git itself and clones the repository, so the files never pass through your machine.

To build from a repository without a Git hosting service, this run serves one with nginx on `127.0.0.1:8088`. The repository has three commits on two branches and a tag, and a folder `sub` with its own `Dockerfile`. Both Dockerfiles copy the context to `/ctx` and print the file `which`, which says what each commit holds:

```console runnable
$ git log --oneline --all --decorate | cat; ls ../srv ../srv/app.git
5eb6ed0 (dev) dev
510d6eb (HEAD -> main) two
77518cb (tag: v1.0) one
../srv:
Dockerfile.txt
app.git
context.tar.gz

../srv/app.git:
HEAD
config
description
hooks
info
objects
packed-refs
refs
```

- **`5eb6ed0 (dev) dev`**, **`510d6eb (HEAD -> main) two`**, **`77518cb (tag: v1.0) one`**: the commits, newest first. `main` is the default branch.
- **`app.git`**: a bare copy of the repository, made with `git clone --bare`. `git update-server-info` wrote the index files that let a Git client clone over plain HTTP, the "dumb" protocol, with no Git program on the server.
- **`context.tar.gz`** and **`Dockerfile.txt`**: two more files for the next section.

nginx serves the folder `srv` as its web root, read-only:

```bash runnable
docker run -d --name gitweb -p 127.0.0.1:8088:80 -v /home/learner/lab/m04/git/srv:/usr/share/nginx/html:ro nginx:alpine
```

The URL alone builds the default branch:

```console runnable
$ docker build --progress=plain -t gitctx http://127.0.0.1:8088/app.git 2>&1 | grep -E '^#1 '; docker run --rm gitctx
#1 [internal] load git source http://127.0.0.1:8088/app.git
#1 0.004 ref: refs/heads/main	HEAD
#1 0.004 510d6eb3f986a88addce8bac10e36edbb86460ec	HEAD
#1 0.006 510d6eb3f986a88addce8bac10e36edbb86460ec	refs/heads/main
#1 0.004 Initialized empty Git repository in /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/2619/fs/
#1 0.007 ref: refs/heads/main	HEAD
#1 0.007 510d6eb3f986a88addce8bac10e36edbb86460ec	HEAD
#1 0.009 fatal: dumb http transport does not support shallow capabilities
#1 0.013 From http://127.0.0.1:8088/app
#1 0.013  * [new branch]      main       -> main
#1 0.013  * [new branch]      main       -> origin/main
#1 0.014 510d6eb3f986a88addce8bac10e36edbb86460ec
#1 DONE 0.1s
root, commit 2
Dockerfile sub which
```

- **`load git source http://127.0.0.1:8088/app.git`**: step `#1` is the clone. A URL ending in `.git` is read as a Git repository.
- **`ref: refs/heads/main HEAD`** and the two lines after it: the remote's references, in the format of `git ls-remote --symref`. BuildKit lists them first to find the default branch and its commit, `510d6eb3…`.
- **`Initialized empty Git repository in /var/lib/docker/containerd/…/snapshots/2619/fs/`**: the clone goes into a snapshot of the image store, not into a folder of yours.
- **`fatal: dumb http transport does not support shallow capabilities`**: "The builder performs a shallow clone of the repository, downloading only the HEAD commit, not the entire history" (from the docs). The dumb protocol cannot fetch only one commit, so this first attempt failed, and BuildKit fetched the branch in full instead: **`* [new branch] main -> main`**. A server that speaks Git's smart HTTP protocol supports the shallow fetch.
- **`root, commit 2`**: the newest commit of `main`.
- **`Dockerfile sub which`**: the context holds the repository's files and no `.git` folder. *Build arguments and scope* in [[buildkit-builds]] keeps it with `BUILDKIT_CONTEXT_KEEP_GIT_DIR=1`.

### Fragments: a ref and a folder

"URL fragments let you clone a specific branch, tag, and subdirectory of a repository" (from the docs). The format is `#ref:dir`, where "`ref` is the name of the branch, tag, or commit hash" and "`dir` is a subdirectory inside the repository" (from the docs). The folder is then the context, and the Dockerfile is read from it:

```console runnable
$ for f in '#v1.0' '#dev' '#main:sub' '#:sub' '#v1.0:sub'; do printf '%-12s ' "$f"; docker build -q -t gitctx "http://127.0.0.1:8088/app.git$f" >/dev/null && docker run --rm gitctx | sed -n 1p; done
#v1.0        root, commit 1
#dev         root, dev branch
#main:sub    sub, commit 2
#:sub        sub, commit 2
#v1.0:sub    sub, commit 1
```

| Fragment | Ref | Folder | Printed |
| --- | --- | --- | --- |
| `#v1.0` | the tag `v1.0` | the root | `root, commit 1` |
| `#dev` | the branch `dev` | the root | `root, dev branch` |
| `#main:sub` | the branch `main` | `sub` | `sub, commit 2` |
| `#:sub` | the default branch | `sub` | `sub, commit 2` |
| `#v1.0:sub` | the tag `v1.0` | `sub` | `sub, commit 1` |

A commit works as the ref too, but "use the full, 40-character string SHA-1 hash of the commit" (from the docs):

```console runnable
$ git rev-parse HEAD; docker build -q -t gitctx http://127.0.0.1:8088/app.git#510d6eb3f986a88addce8bac10e36edbb86460ec >/dev/null && docker run --rm gitctx | sed -n 1p
510d6eb3f986a88addce8bac10e36edbb86460ec
root, commit 2
```

**`root, commit 2`**: the full hash of `main`'s newest commit built it.

```console runnable
$ docker build -q -t gitctx http://127.0.0.1:8088/app.git#510d6eb 2>&1 | tail -1
ERROR: failed to build: failed to stat policy file Dockerfile.rego: failed to load cache key: repository does not contain ref 510d6eb, output: ""
```

**`repository does not contain ref 510d6eb`**: BuildKit looks a fragment up among the remote's references, and a short hash is not one.

The error starts with **`failed to stat policy file Dockerfile.rego`**, which has nothing to do with the cause. Buildx v0.37 looks for an optional build policy named after the Dockerfile before it builds (from the source, `build/opt.go`):

```go
	defaultPolicyFilename := dockerfileName + ".rego"
	if dockerfileDir != "" {
		defaultPolicyFilename = filepath.Join(dockerfileDir, defaultPolicyFilename)
	}
	defaultPolicy := policyFileSpec{
		Filename: defaultPolicyFilename,
		Optional: true,
	}
```

With a Git context that file would be in the repository, so Buildx has to fetch the repository to look for it, and the Git error reaches you wrapped in the policy lookup. Read past the prefix to the real message.

### Queries: branch, tag, subdir, checksum

The same choices can be written as URL queries, which the docs list:

| Query | Meaning |
| --- | --- |
| `branch` | the branch to build |
| `tag` | the tag to build |
| `subdir` | the folder to use as the context |
| `checksum`, or its alias `commit` | the commit the ref must point to |

```console runnable
$ docker build -q -t gitctx 'http://127.0.0.1:8088/app.git?tag=v1.0&subdir=sub' >/dev/null && docker run --rm gitctx | sed -n 1p
sub, commit 1
```

**`sub, commit 1`**: `?tag=v1.0&subdir=sub` is the same as the fragment `#v1.0:sub`. The URL is quoted, because `&` and `?` mean something to the shell.

"A commit hash can be specified as a `checksum` (alias `commit`) query, along with `branch`, `tag`, or other query parameters to verify that the cloned source code matches the expected commit" (from the docs). Unlike a fragment, "Short commit hash is supported with `checksum` (alias `commit`) query" (from the docs):

```console runnable
$ docker build -q -t gitctx 'http://127.0.0.1:8088/app.git?branch=main&checksum=510d6eb' >/dev/null && docker run --rm gitctx | sed -n 1p
root, commit 2
```

**`root, commit 2`**: `main` points to `510d6eb3…`, which starts with `510d6eb`, so the check passed. A check that fails stops the build:

```console runnable
$ docker build --progress=plain -t gitctx 'http://127.0.0.1:8088/app.git?tag=v1.0&commit=deadbeef' 2>&1 | grep -E 'ERROR' | head -2
#1 ERROR: expected checksum to match deadbeef, got 77518cb6f3d0d79f580fadb15a5ad089b330b211
ERROR: failed to build: failed to stat policy file Dockerfile.rego: failed to load cache key: expected checksum to match deadbeef, got 77518cb6f3d0d79f580fadb15a5ad089b330b211
```

- **`#1 ERROR: expected checksum to match deadbeef, got 77518cb6f3d0d79f580fadb15a5ad089b330b211`**: `commit=deadbeef` was read as a checksum, and the tag `v1.0` points to `77518cb6…`, the first commit. This is how a pipeline makes sure a tag was not moved to another commit since it was reviewed.
- The second line is the same error, wrapped in the policy lookup again.

A private repository needs credentials for the clone. *Build secrets* in [[buildkit-builds]] passes a token as the secret `GIT_AUTH_TOKEN` over HTTPS and an SSH agent with `--ssh` for `git@` URLs.

### A Dockerfile of your own with a remote context

"`-f-`" reads the Dockerfile from standard input while the context comes from elsewhere, and the docs show it with a Git URL. The repository's own Dockerfile is not used:

```console runnable
$ printf 'FROM busybox\nCOPY which /\nCMD ["cat", "/which"]\n' | docker build -q -t gitctx -f- http://127.0.0.1:8088/app.git#dev >/dev/null && docker run --rm gitctx
root, dev branch
```

**`root, dev branch`**: the Dockerfile from stdin copied `which` from the `dev` branch.

## A remote tarball or a Dockerfile at a URL

Any other URL is downloaded. "If you pass the URL to a remote tarball, the URL itself is sent to the builder", and the "download operation will be performed on the host where the BuildKit daemon is running" (from the docs). With a remote builder, that is the builder's machine, which needs to reach the URL, not yours. The archive `context.tar.gz` is the project folder:

```console runnable
$ docker build --progress=plain -t tarurl http://127.0.0.1:8088/context.tar.gz 2>&1 | grep -E '^#[12] '; docker run --rm tarurl | head -3
#1 [internal] load remote build context
#1 DONE 0.0s
#2 copy /context /
#2 DONE 0.0s
./.env
./.git/HEAD
./Dockerfile
```

- **`#1 [internal] load remote build context`** and **`#2 copy /context /`**: the two steps the docs show. BuildKit downloaded the file as `/context`, found it was an archive, and unpacked it as the context.
- **`./.env`**, **`./.git/HEAD`**, **`./Dockerfile`**: the first files of the unpacked context, with the archive's `Dockerfile` used.

"Tarball contexts must be tar archives conforming to the standard `tar` Unix format and can be compressed with any one of the `xz`, `bzip2`, `gzip` or `identity` (no compression) formats" (from the docs).

A file that is not an archive is taken as the Dockerfile: "If the remote tarball is a text file, the builder receives no filesystem context, and instead assumes that the remote file is a Dockerfile" (from the docs). `Dockerfile.txt` holds a two-line Dockerfile:

```console runnable
$ docker build --progress=plain -t texturl http://127.0.0.1:8088/Dockerfile.txt 2>&1 | grep -E '^#1 '; docker run --rm texturl
#1 copy /context /
#1 DONE 0.0s
built from a Dockerfile at a URL
```

- **`#1 copy /context /`**: the downloaded file was copied in, as for the archive.
- **`built from a Dockerfile at a URL`**: the downloaded text was the Dockerfile. The build had no other files, the empty context of the docs, so a `COPY` in it would fail with `not found`, as *Your first Dockerfile* showed for a Dockerfile on stdin.

nginx's log shows what all these builds asked for:

```console runnable
$ docker logs gitweb 2>&1 | grep -E 'GET' | awk '{print $7, $9}' | sort | uniq -c | sort -rn | head -8
     25 /app.git/HEAD 200
     24 /app.git/info/refs?service=git-upload-pack 200
      1 /context.tar.gz 200
      1 /app.git/objects/f7/4ac2d8bde8c82dd239565caab8f20a68b8dfd1 200
      1 /app.git/objects/df/7f11f151d46070774b5169d6dd386477ffec19 200
      1 /app.git/objects/c8/b76546afb53d0f8f3234f436b598ca4b12c0a7 200
      1 /app.git/objects/c3/42de5206471e705a03b088d46726eec919f78f 200
      1 /app.git/objects/bb/fe37e6a5114196b064eef7343804e11c1b6192 200
```

- **`24 /app.git/info/refs?service=git-upload-pack 200`**: the reference list. Twelve Git builds ran, the failed ones included, and together they asked for it 24 times. Every build lists the references again, even with everything cached, and that is how BuildKit notices a branch that moved: the same URL builds a new commit as soon as one is pushed.
- **`25 /app.git/HEAD 200`**: the same count, plus the one request the script made to wait for nginx before the first build.
- **`1 /app.git/objects/…`**: each Git object was downloaded once. Later builds found the objects in BuildKit's cache and only listed the references again.
- **`1 /context.tar.gz 200`**: the archive was downloaded once.

## Named contexts

A build can have more than one context. "In addition to the default build context (the positional argument to the `docker build` command), you can also pass additional named contexts to builds", with "the `--build-context` flag, followed by a name-value pair" (from the docs). A named context can be a folder, a Git URL, a tarball URL or an image, and a Dockerfile uses it as it would use a stage: `COPY --from=docs`, `RUN --mount=from=docs`, or `FROM` with the same name as an image to replace that image. *Multi-stage builds* and *RUN cache, bind and tmpfs mounts* in [[buildkit-builds]] use them, and [[bake]] connects one target's result to another's named context.

## Cleaning up

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}}'
nginx:alpine
alpine:3.22
busybox:latest
```

Only the three base images of the module are left: the test images, the `gitweb` container, the build cache and the folders under `~/lab/m04` were removed.

```mistakes
- **Using `*.env` and assuming it is recursive.** A pattern is matched against the whole path from the root, and `*` stops at `/`. Use `**/*.env`.
- **Writing `.` to mean everything.** The pattern `.` is ignored for historical reasons; `*` or `**` exclude everything.
- **Putting a comment after spaces.** Only a `#` in the first column starts a comment; `  # note` is trimmed and becomes the pattern `# note`.
- **Expecting the root `.dockerignore` and a Dockerfile-specific one to add up.** When `name.Dockerfile.dockerignore` exists, the root file is not read at all.
- **Relying on `.dockerignore` for secrets you then `COPY . .` anyway.** Test it: build, then list the files in the image.
- **Ignoring files the build needs**, such as the lockfile, and wondering why `COPY` fails with `not found`.
- **Pinning a Git context with a short hash in the fragment.** `#510d6eb` fails with `repository does not contain ref`; use the full 40 characters, or a short hash as `?checksum=`.
- **Stopping at the first words of a remote build's error.** With Buildx v0.37 a failed clone is reported as `failed to stat policy file Dockerfile.rego: …`; the cause is after it.
- **Forgetting where a remote context is fetched.** BuildKit downloads it, so a remote builder must be able to reach the URL.
```

## Practice

```task
id: ctx-demo
title: Keep secrets and logs out
goal: |
  In `~/lab/m04/ctx`, create `app.txt`, `secret.env` and `logs/debug.log`. Write a `.dockerignore` that excludes `.env` files and the `logs` folder, and a Dockerfile based on `alpine:3.22` that copies the whole context to `/ctx/`. Build it as `ctx-demo`.
hints:
  - "`mkdir -p ~/lab/m04/ctx/logs`, then `touch` the three files."
checks:
  - name: app.txt is in the image, secret.env and logs are not
    run: docker run --rm ctx-demo sh -c 'test -f /ctx/app.txt && test ! -e /ctx/secret.env && test ! -e /ctx/logs && echo ok'
    expect: ok
  - name: The files were ignored, not deleted from the project
    run: test -f /home/learner/lab/m04/ctx/secret.env && test -f /home/learner/lab/m04/ctx/logs/debug.log && echo still-there
    expect: still-there
solution: |
  mkdir -p /home/learner/lab/m04/ctx/logs && cd /home/learner/lab/m04/ctx
  touch app.txt secret.env logs/debug.log
  printf '*.env\nlogs/\n' > .dockerignore
  printf 'FROM alpine:3.22\nCOPY . /ctx/\n' > Dockerfile
  docker build -t ctx-demo .
  cd ~
```

```task
id: git-subdir
title: A tag and a folder from Git
goal: |
  The button below starts `gitweb`, an nginx server on `127.0.0.1:8088` that serves the repository `http://127.0.0.1:8088/site.git`. Its default branch prints `version 2`, and the tag `v1.0` prints `version 1`. The Dockerfile lives in the folder `web`. Build the folder `web` of the tag `v1.0`, straight from the URL, into the image `git-site`, and make the build check that `v1.0` still points to the commit whose hash starts with the contents of `~/lab/m04/gitsite/commit.txt`.
hints:
  - "A fragment is `#ref:dir`, and a query is `?tag=…&subdir=…`. Only the query form can carry a checksum."
  - "`docker build -t git-site \"http://127.0.0.1:8088/site.git?tag=v1.0&subdir=web&checksum=$(cat ~/lab/m04/gitsite/commit.txt)\"`"
setup: |
  rm -rf /home/learner/lab/m04/gitsite && mkdir -p /home/learner/lab/m04/gitsite/srv && cd /home/learner/lab/m04/gitsite
  git init -q -b main work
  cd work
  mkdir web
  printf 'FROM alpine:3.22\nCOPY version.txt /\nCMD ["cat", "/version.txt"]\n' > web/Dockerfile
  echo "version 1" > web/version.txt
  git add web
  git -c user.name=lab -c user.email=lab@example.com commit -qm one
  git tag v1.0
  git rev-parse --short v1.0 > ../commit.txt
  echo "version 2" > web/version.txt
  git -c user.name=lab -c user.email=lab@example.com commit -qam two
  cd .. && git clone -q --bare work srv/site.git && rm -rf work
  git -C srv/site.git update-server-info
  docker buildx history ls --format '{{.Ref}} {{.Name}}' | awk '/site.git/ {print $1}' | xargs -r docker buildx history rm
  docker rm -f -v gitweb >/dev/null 2>&1
  docker run -d --name gitweb -p 127.0.0.1:8088:80 -v /home/learner/lab/m04/gitsite/srv:/usr/share/nginx/html:ro nginx:alpine >/dev/null
  for i in $(seq 50); do curl -s -o /dev/null 127.0.0.1:8088/site.git/HEAD && break; sleep 0.2; done
checks:
  - name: The image prints the tagged version
    run: docker run --rm git-site
    expect: version 1
  - name: The builder fetched the repository from the server
    run: docker logs gitweb 2>/dev/null | grep -c 'GET /site.git/info/refs' | awk '{if ($1 > 0) print "fetched"; else print "none"}'
    expect: fetched
  - name: The build's URL carried a checksum
    run: docker buildx history ls --format '{{.Name}}' | grep -c 'site\.git?.*checksum=' | awk '{if ($1 > 0) print "checked"; else print "none"}'
    expect: checked
solution: |
  cd /home/learner/lab/m04/gitsite
  docker build -t git-site "http://127.0.0.1:8088/site.git?tag=v1.0&subdir=web&checksum=$(cat commit.txt)"
  cd ~
```

```exercise
id: ignore-file
title: Write a thorough .dockerignore
prompt: |
  `~/lab/m04/project` holds a small app. Write its `.dockerignore` so that the builder receives **only** what the image needs:

  - no `node_modules` folder
  - no `.env` files, at any depth
  - no `.log` files, at any depth, **except** `keep.log` at the root
  - no `dist` folder

  The checker builds an image that copies the whole context and lists what arrived.
file: /home/learner/lab/m04/project/.dockerignore
lang: shell
starter: |
  # keep the build context small and free of secrets
lint:
  - name: Uses ** for files at any depth
    match: '\*\*/'
  - name: Has an exception for keep.log
    match: '^!\s*/?keep\.log'
before: |
  cd /home/learner/lab/m04/project
  mkdir -p src config node_modules/left-pad dist logs
  touch src/index.js package.json config/prod.env .env node_modules/left-pad/index.js dist/bundle.js logs/app.log src/debug.log keep.log
  printf 'FROM alpine:3.22\nCOPY . /ctx/\nCMD ["find", "/ctx", "-type", "f"]\n' > Dockerfile
  docker build -q -t ignore-check . >/dev/null 2>&1
checks:
  - name: The image received exactly the files it needs
    run: docker run --rm ignore-check | sort | tr '\n' ' '
    expect: /ctx/.dockerignore /ctx/Dockerfile /ctx/keep.log /ctx/package.json /ctx/src/index.js
solution: |
  # keep the build context small and free of secrets
  node_modules
  dist
  **/*.env
  **/*.log
  !keep.log
```
