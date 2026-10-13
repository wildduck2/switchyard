---
id: remaining-instructions
title: The rest of the Dockerfile
summary: "Every instruction the earlier lessons left out, tested on Docker 29.8.1. Place parser directives; download with ADD, read the HEAD and ETag requests it sends on every build, and pin URLs and Git refs with --checksum (and learn when a changed file is caught); copy with --parents, --exclude, --link, --chmod and --chown, including three --chown forms the docs get wrong and directories made with mode 640; run steps with no network, the host's network, every capability or a CDI device; change the shell; and see what VOLUME, STOPSIGNAL, HEALTHCHECK and ONBUILD store and when they act."
minutes: 60
objectives:
  - "Place parser directives, and change the escape character for a whole Dockerfile"
  - "Use `ADD` for local archives, URLs and Git repositories, and pin them with `--checksum`, knowing what the build cache does to the check"
  - "Predict where `COPY` and `ADD` put files: trailing slashes, several sources, `--parents` with a pivot, and `--exclude` patterns"
  - "Explain what `--link` changes in the cache, in symlinks and in `/tmp`"
  - "Set modes and owners with `--chmod` and `--chown`, including symbolic modes, the directories a copy creates and names that do not exist"
  - "Run a step with `RUN --network`, `--security=insecure` and `--device`, and grant the entitlements each needs"
  - "Change the shell with `SHELL`, and know what `VOLUME`, `STOPSIGNAL`, `HEALTHCHECK`, `MAINTAINER` and `ONBUILD` put in an image and do later"
sources:
  - title: "Dockerfile reference: parser directives"
    url: https://docs.docker.com/reference/dockerfile/#parser-directives
  - title: "Dockerfile reference: ADD"
    url: https://docs.docker.com/reference/dockerfile/#add
  - title: "Dockerfile reference: COPY"
    url: https://docs.docker.com/reference/dockerfile/#copy
  - title: "Dockerfile reference: ONBUILD"
    url: https://docs.docker.com/reference/dockerfile/#onbuild
  - title: "Dockerfile reference: RUN --network"
    url: https://docs.docker.com/reference/dockerfile/#run---network
  - title: "Dockerfile reference: RUN --security"
    url: https://docs.docker.com/reference/dockerfile/#run---security
  - title: "Dockerfile reference: RUN --device"
    url: https://docs.docker.com/reference/dockerfile/#run---device
  - title: "Dockerfile reference: SHELL"
    url: https://docs.docker.com/reference/dockerfile/#shell
  - title: "Dockerfile reference: VOLUME"
    url: https://docs.docker.com/reference/dockerfile/#volume
  - title: "Dockerfile reference: STOPSIGNAL"
    url: https://docs.docker.com/reference/dockerfile/#stopsignal
  - title: "Dockerfile reference: MAINTAINER"
    url: https://docs.docker.com/reference/dockerfile/#maintainer-deprecated
resources:
  - title: Dockerfile release notes
    url: https://docs.docker.com/build/buildkit/dockerfile-release-notes/
    kind: reference
    note: "Which Dockerfile version added each flag, for builders older than the one you use."
  - title: Custom Dockerfile syntax
    url: https://docs.docker.com/build/buildkit/frontend/
    kind: docs
    note: "What the syntax directive fetches, the stable and labs channels, and pinning a version."
  - title: "Best practices: ADD or COPY"
    url: https://docs.docker.com/build/building/best-practices/#add-or-copy
    kind: guide
    note: "When each one is the right choice, and why ADD with a checksum beats curl in a RUN."
  - title: "SHELL and pipefail"
    url: https://docs.docker.com/build/building/best-practices/#using-pipes
    kind: guide
    note: "Why a failing command in a pipe goes unnoticed, and the SHELL line that fixes it."
  - title: "BuildKit: frontend/dockerfile/dockerfile2llb/convert_copy.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/frontend/dockerfile/dockerfile2llb/convert_copy.go
    kind: reference
    note: "How ADD names a download, where --checksum is refused, and how a Git source is pinned."
  - title: "BuildKit: source/http/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/http/source.go
    kind: reference
    note: "The HEAD request with the stored ETag, and the digest mismatch error."
  - title: "BuildKit: client/llb/fileop.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/client/llb/fileop.go
    kind: reference
    note: "How --chown is split at the colon, and why an empty group becomes 0."
  - title: "fsutil: copy/copy.go"
    url: https://github.com/tonistiigi/fsutil/blob/83cac42c1c52/copy/copy.go
    kind: reference
    note: "The copy code BuildKit uses: the mode and owner of the directories a copy creates."
  - title: Container Device Interface
    url: https://github.com/cncf-tags/container-device-interface
    kind: spec
    note: "The spec format for the devices RUN --device and docker run --device request."
---

`FROM`, `RUN`, `COPY`, `ENV`, `ARG`, `CMD` and `ENTRYPOINT` build most images. The rest of the Dockerfile reference covers what they cannot do:

- downloads checked against a digest, and Git checkouts pinned to a commit
- copies that keep their directories, leave files out or stay independent of the layers below
- file modes and owners set as files are copied
- build steps with a different network or more privileges, or with a device
- a stricter shell, volumes, a stop signal, and instructions that run in someone else's build

This lesson runs each one on Docker 29.8.1, whose builder is BuildKit v0.33.0, and reads the output line by line. Where BuildKit and the docs disagree, the lesson shows both and quotes the source.

## Parser directives

A parser directive looks like a comment, but changes how the rest of the file is read. From the docs:

> Parser directives are optional, and affect the way in which subsequent lines in a Dockerfile are handled. Parser directives don't add layers to the build, and don't show up as build steps. Parser directives are written as a special type of comment in the form `# directive=value`. A single directive may only be used once.

There are three:

- **`syntax`** picks the Dockerfile frontend, the program that turns the Dockerfile into build steps. *Your first Dockerfile* introduced it, and *Build arguments and scope* in [[buildkit-builds]] shows the pull it causes.
- **`check`** configures the build checks, as in *Build checks and heredocs*.
- **`escape`** changes the escape character. This section uses it to test the rules.

The rules, from the docs:

- "Once a comment, empty line or builder instruction has been processed, BuildKit no longer looks for parser directives. Instead it treats anything formatted as a parser directive as a comment and doesn't attempt to validate if it might be a parser directive. Therefore, all parser directives must be at the top of a Dockerfile."
- "Parser directive keys, such as `syntax` or `check`, aren't case-sensitive, but they're lowercase by convention. Values for a directive are case-sensitive."
- "Line continuation characters aren't supported in parser directives."
- "Non line-breaking whitespace is permitted in a parser directive."
- An unknown directive, such as `# unknowndirective=value`, "is treated as a comment because it isn't recognized".

### escape

"The `escape` directive sets the character used to escape characters in a Dockerfile. If not specified, the default escape character is `\`" (from the docs). Here it becomes the backtick, which Windows Dockerfiles use because `\` separates their paths:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep ' one'
# escape=`
FROM alpine:3.22
RUN echo one `
  two
#5 [2/2] RUN echo one   two
#5 0.170 one two
```

- **`` # escape=` ``**: line 1, so it is a directive.
- **`` RUN echo one ` ``**: the backtick at the end of the line now continues the instruction onto the next line, as `\` normally would.
- **`#5 [2/2] RUN echo one   two`**: the step's name. The two lines were joined into one `RUN`; the spaces are the indentation of `  two`.
- **`#5 0.170 one two`**: what `echo` printed, 0.170 seconds into the step. The shell collapsed the spaces between the arguments.

The same file with a comment added above the directive:

```console runnable
$ head -n 2 Dockerfile; docker build . 2>&1 | tail -n 1
# a comment first
# escape=`
ERROR: failed to build: failed to solve: dockerfile parse error on line 5: unknown instruction: two
```

- **`# a comment first`**: the first line is now an ordinary comment, so BuildKit stopped looking for directives.
- **`` # escape=` ``**: read as a comment, with no warning. The escape character is still `\`.
- **`dockerfile parse error on line 5: unknown instruction: two`**: the backtick no longer continued the `RUN`, so line 5, `  two`, had to be an instruction of its own. The ignored directive surfaced as an error on a line that looks correct.

Case and whitespace:

```console runnable
$ head -n 1 Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep ' one'
#  ESCAPE = `
#5 [2/2] RUN echo one   two
#5 0.179 one two
```

**`` #  ESCAPE = ` ``**: an uppercase key with spaces around the `=` still works; the two lines were joined again. Keys ignore case, and spaces and tabs are allowed.

A directive given twice:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
# escape=`
# escape=\\
FROM alpine:3.22
ERROR: failed to build: failed to solve: only one escape parser directive can be used
```

**`only one escape parser directive can be used`**: an error, not a warning. "A single directive may only be used once."

### Values are case-sensitive

The key ignores case; the value does not. The docs give this exact example as invalid, because "the check name must use Pascal case, not lowercase":

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null | grep WARNING
# check=skip=jsonargsrecommended
FROM alpine:3.22
CMD echo hi
WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
```

- **`# check=skip=jsonargsrecommended`**: the rule's name in lowercase.
- **`WARNING: JSONArgsRecommended`**: the rule still fired. Nothing reports the unknown name; the skip simply matched no rule. Written `JSONArgsRecommended`, it would have been skipped.

### The escape character inside a line

"The escape character is used both to escape characters in a line, and to escape a newline. [...] Note that regardless of whether the `escape` parser directive is included in a Dockerfile, escaping is not performed in a `RUN` command, except at the end of a line" (from the docs):

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ [AB]='
FROM alpine:3.22
ENV A=one\ two
RUN echo "A=$A" && echo 'B=three\ four'
#5 0.151 A=one two
#5 0.151 B=three\ four
```

- **`ENV A=one\ two`**: the builder parsed this line itself. `\ ` escaped the space, so the value is **`one two`**, without the backslash.
- **`echo 'B=three\ four'`**: a `RUN` line goes to the shell as written. The backslash reached `sh`, and inside single quotes `sh` prints it: **`B=three\ four`**.

## ADD

`ADD` copies files into the image, like `COPY`, from three more kinds of source. From the docs:

```dockerfile
ADD [OPTIONS] <src> ... <dest>
ADD [OPTIONS] ["<src>", ... "<dest>"]
```

"The latter form is required for paths containing whitespace." The options, with the first Dockerfile version that has each:

| Option | Dockerfile version | What it does |
| --- | --- | --- |
| `--keep-git-dir` | 1.1 | Keep `.git` in a Git checkout |
| `--checksum` | 1.6 | Verify an HTTP download or a Git commit |
| `--chmod` | 1.2 | Set the mode, as `COPY --chmod` |
| `--chown` | (any) | Set the owner, as `COPY --chown` |
| `--link` | 1.4 | Copy into a layer of its own, as `COPY --link` |
| `--unpack` | 1.17 | Unpack an archive, or not |
| `--exclude` | 1.19 | Leave out matching files, as `COPY --exclude` |

"BuildKit detects the type of `<src>` and processes it accordingly" (from the docs):

- a local file or directory is copied, like `COPY`
- a local tar archive is unpacked
- a URL is downloaded
- a Git repository is cloned

```diagram add-sources
ADD unpacks a local archive, copies a download as it is, and checks out a Git ref.
```

The docs' advice is to use `COPY` for ordinary files and keep `ADD` for what only it does (*Best practices: ADD or COPY*, in the resources below).

### Local tar archives

"When using a local tar archive as the source for `ADD`, and the archive is in a recognized compression format (`gzip`, `bzip2`, `xz` or `zstd`, or uncompressed), the archive is decompressed and extracted into the specified destination" (from the docs). The test makes one archive in every format, plus three that are not what their names say. `od -c` prints each file's first six bytes:

```console runnable
$ for f in tool.tar tool.tar.gz tool.tar.bz2 tool.tar.xz tool.tar.zst data.bin empty.tar.gz; do printf '%-13s %5s ' $f $(stat -c %s $f); od -An -c -N6 $f | tr -s ' ' | head -n 1; [ -s $f ] || echo; done
tool.tar       2560  b i n / \0 \0
tool.tar.gz     147  037 213 \b \0 \0 \0
tool.tar.bz2    159  B Z h 9 1 A
tool.tar.xz     188  375 7 z X Z \0
tool.tar.zst    130  ( 265 / 375 d \0
data.bin        147  037 213 \b \0 \0 \0
empty.tar.gz      0
```

Each format begins with its own magic bytes, and those are what BuildKit reads:

- **`tool.tar`**: **`b i n /`**. A plain tar starts with the name of its first entry, the `bin` directory, padded with `\0`.
- **`tool.tar.gz`**: **`037 213`**, octal for `1f 8b`, gzip's magic. **`\b`** is byte 8, gzip's deflate method.
- **`tool.tar.bz2`**: **`B Z h 9`**, bzip2 with 900 kB blocks, then **`1 A`**, the start of its block marker.
- **`tool.tar.xz`**: **`375 7 z X Z \0`**, `fd 37 7a 58 5a 00`, xz's magic.
- **`tool.tar.zst`**: **`( 265 / 375`**, `28 b5 2f fd`, zstd's magic.
- **`data.bin`**: a copy of the gzip file under a name that says nothing.
- **`empty.tar.gz`**: **`0`** bytes, a tar name with no tar inside.

Each one `ADD`ed, plus an `ADD --unpack=false` and a `COPY`:

```console runnable
$ cat Dockerfile; docker build -q -t arch . >/dev/null && docker run --rm arch sh -c 'find /x -type f | sort | xargs stat -c "%A %u:%g %n"'
FROM alpine:3.22
ADD tool.tar /x/tar/
ADD tool.tar.gz /x/gz/
ADD tool.tar.bz2 /x/bz2/
ADD tool.tar.xz /x/xz/
ADD tool.tar.zst /x/zst/
ADD data.bin /x/bin/
ADD empty.tar.gz /x/empty/
ADD --unpack=false keep.tar.gz /x/keep/
COPY tool.tar.gz /x/copy/
-rwxr-xr-x 0:0 /x/bin/bin/tool
-rwxr-xr-x 0:0 /x/bz2/bin/tool
-rw-r--r-- 0:0 /x/copy/tool.tar.gz
-rw-r--r-- 0:0 /x/empty/empty.tar.gz
-rwxr-xr-x 0:0 /x/gz/bin/tool
-rw-r--r-- 0:0 /x/keep/keep.tar.gz
-rwxr-xr-x 0:0 /x/tar/bin/tool
-rwxr-xr-x 0:0 /x/xz/bin/tool
-rwxr-xr-x 0:0 /x/zst/bin/tool
```

Read it by directory:

- **`/x/tar`**, **`/x/gz`**, **`/x/bz2`**, **`/x/xz`**, **`/x/zst`**: each holds **`bin/tool`**, unpacked, with the mode stored in the archive, **`-rwxr-xr-x`**. All five formats work.
- **`/x/bin/bin/tool`**: `data.bin` was unpacked too. "Whether a file is identified as a recognized compression format or not is done solely based on the contents of the file, not the name of the file" (from the docs).
- **`/x/empty/empty.tar.gz`**: copied as a file. The docs' example is this one: "if an empty file happens to end with `.tar.gz` this isn't recognized as a compressed file and doesn't generate any kind of decompression error message".
- **`/x/keep/keep.tar.gz`**: `--unpack=false` copies a local archive as it is.
- **`/x/copy/tool.tar.gz`**: `COPY` never unpacks.
- **`0:0`**: every file is owned by root. The archive's owners were not kept, because they were the IDs of whoever made the archive on another machine.

"When a directory is extracted, it has the same behavior as `tar -x`" (from the docs): files already at the destination stay, and files from the archive win where the names clash.

### Files from a URL

The test runs nginx on the node at `localhost:8000`, serving a folder that has `note.txt`, last modified on 2021-03-04. Its response headers first:

```console runnable
$ curl -sI http://localhost:8000/note.txt | grep -iE '^(last-modified|etag)'
Last-Modified: Thu, 04 Mar 2021 05:06:07 GMT
ETag: "60406abf-9"
```

- **`Last-Modified`**: the file's modification time.
- **`ETag`**: nginx's tag for this version of the file, built from that time (`60406abf`) and the size (`9`) in hex. A changed file gets a new tag.

Four downloads:

```console runnable
$ cat Dockerfile; docker build -q -t url . >/dev/null && docker run --rm url sh -c 'find /dl -type f | sort | xargs stat -c "%A %4s %y %n"'
FROM alpine:3.22
ADD http://localhost:8000/note.txt /dl/
ADD http://localhost:8000/note.txt /dl/renamed.txt
ADD http://localhost:8000/tool-1.2.tar.gz /dl/
ADD --unpack=true http://localhost:8000/tool-1.2.tar.gz /dl/unpacked/
-rw-------    9 2021-03-04 05:06:07.000000000 +0000 /dl/note.txt
-rw-------    9 2021-03-04 05:06:07.000000000 +0000 /dl/renamed.txt
-rw-------  147 2026-10-05 16:07:19.000000000 +0000 /dl/tool-1.2.tar.gz
-rwxr-xr-x   24 2026-10-05 16:04:10.000000000 +0000 /dl/unpacked/bin/tool
```

- **`-rw-------`**: mode 600 on every download. "In the case where source is a remote file URL, the destination will have permissions of 600" (from the docs).
- **`2021-03-04 05:06:07`**: the mtime of `note.txt` is the `Last-Modified` header. "If the HTTP response contains a `Last-Modified` header, the timestamp from that header will be used to set the `mtime` on the destination file" (from the docs).
- **`/dl/note.txt`**: the destination ended with `/`, so the name came from the URL. **`/dl/renamed.txt`**: no `/`, so the destination is the file's name.
- **`/dl/tool-1.2.tar.gz`**: **`147`** bytes, still the archive. "If remote file is a tar archive, the archive is not extracted by default."
- **`/dl/unpacked/bin/tool`**: `--unpack=true` unpacked the download. The mode and time are from the archive's entry.

Where the name comes from, tested on two URLs. The server sends `/download` with a `Content-Disposition` header that names it `report.txt`, the header a browser uses to name a download:

```console runnable
$ curl -sI http://localhost:8000/download | grep -i disposition; cat Dockerfile; docker build -q -t url2 . >/dev/null && docker run --rm url2 sh -c 'ls /root /dl'
Content-Disposition: attachment; filename="report.txt"
FROM alpine:3.22
ADD http://localhost:8000/ /root/
ADD http://localhost:8000/download /dl/
/dl:
download

/root:
__unnamed__
```

- **`/root/__unnamed__`**: the URL's path is `/`, with no name in it. The docs say such a URL "doesn't work"; BuildKit downloads it under a made-up name.
- **`/dl/download`**: the file is named after the URL's last path segment. `report.txt`, from the header, was not used.

Both come from the Dockerfile frontend, which picks the name before anything is downloaded (from the source, `dockerfile2llb/convert_copy.go`):

```go
			u, err := url.Parse(src)
			f := "__unnamed__"
			if err == nil {
				if base := path.Base(u.Path); base != "." && base != "/" {
					f = base
				}
			}

			var checksum digest.Digest
			if cfg.checksum != "" {
				checksum, err = digest.Parse(cfg.checksum)
				if err != nil {
					return err
				}
			}

			st := llb.HTTP(src, llb.Filename(f), llb.WithCustomName(pgName), llb.Checksum(checksum), dfCmd(cfg.params))
```

`f` starts as `"__unnamed__"` and becomes the last segment of the path when there is one. `llb.Filename(f)` hands that name to the HTTP source, which looks at `Content-Disposition` only when no name was given, and the frontend always gives one.

URLs that need a login use a build secret: "You can use the `HTTP_AUTH_HEADER_<host>` and `HTTP_AUTH_TOKEN_<host>` secrets to set credentials for remote sources" (from the docs). *Build secrets* in [[buildkit-builds]] shows them.

### Every build asks the server

A URL can change between builds, so BuildKit checks it every time. The nginx log shows each request; the `awk` prints the method, the path and the status of the lines for `note.txt`:

```console runnable
$ cat Dockerfile; docker build -q . >/dev/null; docker logs files 2>/dev/null | awk '$7=="/note.txt" {print $6, $7, $9}' | tr -d '"'
FROM alpine:3.22
ADD http://localhost:8000/note.txt /n/
HEAD /note.txt 200
GET /note.txt 200
HEAD /note.txt 304
```

The log holds every request since nginx started, so the lines add up:

- **`HEAD /note.txt 200`**: the `curl -sI` above.
- **`GET /note.txt 200`**: the four-download build. Its two `ADD`s of `note.txt` shared one download.
- **`HEAD /note.txt 304`**: this build. BuildKit already had the file, so it sent a `HEAD` request with the stored ETag in an `If-None-Match` header. **`304`** is Not Modified: nginx confirmed it was the same file, and nothing was downloaded.

Again, without changes:

```console runnable
$ docker build -q . >/dev/null; docker logs files 2>/dev/null | awk '$7=="/note.txt" {print $6, $7, $9}' | tr -d '"'
HEAD /note.txt 200
GET /note.txt 200
HEAD /note.txt 304
HEAD /note.txt 304
```

One more **`HEAD /note.txt 304`**, and the step came from the cache. Now the file changes on the server:

```console runnable
$ echo 'hello v2' > /home/learner/lab/m04/rest/www/note.txt; docker build -q . >/dev/null; docker logs files 2>/dev/null | awk '$7=="/note.txt" {print $6, $7, $9}' | tr -d '"'
HEAD /note.txt 200
GET /note.txt 200
HEAD /note.txt 304
HEAD /note.txt 304
HEAD /note.txt 200
GET /note.txt 200
```

- **`HEAD /note.txt 200`**: the ETag no longer matched, so nginx answered 200 instead of 304.
- **`GET /note.txt 200`**: BuildKit downloaded the new version, and the steps after it ran again.

The `HEAD` is BuildKit's choice (from the source, `source/http/source.go`):

```go
	// Some servers seem to have trouble supporting If-None-Match properly even
	// though they return ETag-s. So first, optionally try a HEAD request with
	// manual ETag value comparison.
	if len(m) > 0 {
		req.Method = "HEAD"
		// we need to add accept-encoding header manually because stdlib only adds it to GET requests
		// some servers will return different etags if Accept-Encoding header is different
		req.Header.Set("Accept-Encoding", "gzip")
		resp, err := client.Do(req)
		if err == nil {
			if resp.StatusCode == http.StatusOK || resp.StatusCode == http.StatusNotModified {
```

"Like any other file processed during an `ADD`, `mtime` isn't included in the determination of whether or not the file has changed and the cache should be updated" (from the docs). The ETag and the content decide.

### --checksum: a download that cannot change

Without a checksum, a build uses whatever the server sends that day. "The `--checksum` flag lets you verify the checksum of a remote Git or HTTP resource" (from the docs); for HTTP, "the checksum is the SHA-256 content digest, formatted as `sha256:<hash>`. SHA-256 is the only supported hash algorithm." The digest of the release:

```console runnable
$ sha256sum /home/learner/lab/m04/rest/www/tool-1.2.tar.gz
e91624b9f7a45ba89a7ee5631f59b6e70383a031b409f7259499327fba5d1ad4  /home/learner/lab/m04/rest/www/tool-1.2.tar.gz
```

Pinned in the Dockerfile:

```console runnable
$ cat Dockerfile; docker build -q -t tool:1.2 . >/dev/null && docker run --rm tool:1.2
FROM alpine:3.22
ADD --unpack=true --checksum=sha256:e91624b9f7a45ba89a7ee5631f59b6e70383a031b409f7259499327fba5d1ad4 \
    http://localhost:8000/tool-1.2.tar.gz /opt/tool/
CMD ["/opt/tool/bin/tool"]
tool 1.2
```

- **`--unpack=true`**: unpack the archive into `/opt/tool/`.
- **`--checksum=sha256:e91624b9…`**: the digest from `sha256sum`.
- **`tool 1.2`**: the image runs the unpacked tool.

Someone now replaces the file on the server, here by appending one byte:

```console runnable
$ printf x >> /home/learner/lab/m04/rest/www/tool-1.2.tar.gz; docker build -q -t tool:1.2 . >/dev/null && echo built
built
```

**`built`**: no error. With a checksum, BuildKit does not ask the server at all; the checksum is the cache key (from the source, `source/http/source.go`):

```go
func (hs *httpSourceHandler) resolveMetadataStatic(ctx context.Context, jobCtx solver.JobContext) (*Metadata, error) {
	if hs.src.Checksum != "" {
		return &Metadata{
			Digest:   hs.src.Checksum,
			Filename: getFileName(hs.src.URL, hs.src.Filename, nil),
		}, nil
	}
```

With `hs.src.Checksum` set, the metadata is the checksum and a name, made without a request. The cache already had a step with that key, so the step was reused.

`--no-cache` does not change that:

```console runnable
$ docker build --no-cache -q -t tool:1.2 . >/dev/null && docker run --rm tool:1.2; docker logs files 2>/dev/null | grep -c 'GET /tool-1.2.tar.gz'
tool 1.2
2
```

- **`tool 1.2`**: the image still has the original archive.
- **`2`**: nginx has served `tool-1.2.tar.gz` twice since it started: to the four-download build and to the first checksum build. The file on the server is the changed one, so a new download would have failed the check; BuildKit reused the archive it already had under that digest.

After `docker builder prune` removes everything BuildKit stored, the build must download:

```console runnable
$ docker builder prune -af >/dev/null; docker build . 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: digest mismatch sha256:1dcc823a160c5ab748694feb19fb23f28b53501932f9dc260af81d2a76e7f3ae: sha256:e91624b9f7a45ba89a7ee5631f59b6e70383a031b409f7259499327fba5d1ad4
```

**`digest mismatch sha256:1dcc823a…: sha256:e91624b9…`**: the digest of what arrived, then the one the Dockerfile expects. The build stops. The check runs where the download is saved (from the source, `source/http/source.go`):

```go
	if hs.resolved != nil && dgst != hs.resolved.Digest {
		ref.Release(context.TODO())
		return nil, errors.Errorf("digest mismatch %s: %s", dgst, hs.resolved.Digest)
	}
```

The file is restored, and the Dockerfile pinned with the SHA-512 digest instead:

```console runnable
$ head -n 2 Dockerfile | cut -c1-40; docker build . 2>&1 | tail -n 1 | cut -c1-150
FROM alpine:3.22
ADD --checksum=sha512:0f00e1db89f404fa0e
ERROR: failed to build: failed to solve: digest mismatch sha256:e91624b9f7a45ba89a7ee5631f59b6e70383a031b409f7259499327fba5d1ad4: sha512:0f00e1db89f40
```

**`digest mismatch sha256:e91624b9…: sha512:0f00e1db…`**: BuildKit computed the SHA-256 digest of the download and compared it with a SHA-512 one, which can never match. Only `sha256:` works.

Three more mistakes, in three Dockerfiles:

```console runnable
$ for f in a b c; do sed -n 2p Dockerfile.$f | cut -c1-34; docker build -f Dockerfile.$f . 2>&1 | tail -n 1; done
COPY http://localhost:8000/note.tx
ERROR: failed to build: failed to solve: source can't be a URL for COPY
COPY --checksum=sha256:e91624b9f7a
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: unknown flag: --checksum
ADD --checksum=sha256:e91624b9f7a4
ERROR: failed to build: failed to solve: checksum requires HTTP(S) or Git sources
```

- **`source can't be a URL for COPY`**: only `ADD` downloads.
- **`unknown flag: --checksum`**: `COPY` has no `--checksum`. The parser stops it before anything else.
- **`checksum requires HTTP(S) or Git sources`**: a local file has nothing to verify against.

The checks behind the last error, and one more (from the source, `dockerfile2llb/convert_copy.go`):

```go
	if cfg.checksum != "" {
		if !cfg.isAddCommand {
			return errors.New("checksum can't be specified for COPY")
		}
		if len(cfg.params.SourcePaths) != 1 {
			return errors.New("checksum can't be specified for multiple sources")
		}
		if !isHTTPSource(cfg.params.SourcePaths[0]) && !isGitSource(cfg.params.SourcePaths[0]) {
			return errors.New("checksum requires HTTP(S) or Git sources")
		}
	}
```

A checksum also needs exactly one source.

```quiz
id: add-remote-archive
question: "`ADD https://example.com/app-2.0.tar.gz /opt/` builds, but the image has `/opt/app-2.0.tar.gz` instead of the files inside it. Why?"
options:
  - text: "ADD unpacks local archives only; a download is copied as it is unless you add --unpack=true"
    correct: true
  - text: "The destination needs a trailing /app"
    why: "The destination is fine; downloads are not unpacked."
  - text: "ADD needs --checksum before it unpacks anything"
    why: "--checksum verifies the download; it does not unpack it."
  - text: "Only COPY unpacks archives"
    why: "COPY never unpacks anything."
explain: "Add --unpack=true, or unpack it in a RUN."
```

```quiz
id: checksum-cache
question: "A Dockerfile has `ADD --checksum=sha256:<digest> https://example.com/tool.tgz /opt/`. The file on the server is replaced. What does the next `docker build --no-cache` do on a builder that built this before?"
options:
  - text: "It builds with the archive it already has, without asking the server"
    correct: true
  - text: "It downloads the new file and fails with a digest mismatch"
    why: "That happens only when BuildKit has no stored download with that digest, for example after docker builder prune."
  - text: "It downloads the new file and builds with it"
    why: "A pinned download can never change; a new file would fail the check."
  - text: "It sends a HEAD request and fails because the ETag changed"
    why: "With a checksum, BuildKit does not contact the server when it has that digest."
explain: "The checksum is the cache key and the identity of the file. A mismatch appears when the builder has to download again."
```

### Git repositories

"To use a Git repository as the source for `ADD`, you can reference the repository's HTTP or SSH address as the source. The repository is cloned to the specified destination in the image" (from the docs). The test serves a bare repository from the same nginx, using Git's plain HTTP protocol. It has two commits, tagged `v1` and `v2`:

```console runnable
$ git ls-remote http://localhost:8000/site.git
942001eaf517ffb9a040d4a90b5c1d28edc68d48	HEAD
942001eaf517ffb9a040d4a90b5c1d28edc68d48	refs/heads/main
09ac641057bf196c636cea46dfc663fcf94758f1	refs/tags/v1
942001eaf517ffb9a040d4a90b5c1d28edc68d48	refs/tags/v2
```

- **`09ac6410…  refs/tags/v1`**: the commit of the tag `v1`.
- **`942001ea…`**: `v2`, the branch `main` and **`HEAD`** all point at the second commit.

Four checkouts:

```console runnable
$ cat Dockerfile; docker build -q -t git-demo . >/dev/null && docker run --rm git-demo sh -c 'cat /g/v1/VERSION /g/head/VERSION /g/sub/info.txt; find /g -maxdepth 2 | sort; stat -c "%A %n" /g/v1/run.sh /g/v1/private.txt /g/v1/sub'
FROM alpine:3.22
ADD http://localhost:8000/site.git#v1 /g/v1
ADD --keep-git-dir=true http://localhost:8000/site.git#v1 /g/kept
ADD http://localhost:8000/site.git#v2:sub /g/sub
ADD http://localhost:8000/site.git /g/head
v1
v2
sub of v2
/g
/g/head
/g/head/VERSION
/g/head/private.txt
/g/head/run.sh
/g/head/sub
/g/kept
/g/kept/.git
/g/kept/VERSION
/g/kept/private.txt
/g/kept/run.sh
/g/kept/sub
/g/sub
/g/sub/info.txt
/g/v1
/g/v1/VERSION
/g/v1/private.txt
/g/v1/run.sh
/g/v1/sub
-rwxr-xr-x /g/v1/run.sh
-rw-r--r-- /g/v1/private.txt
drwxr-xr-x /g/v1/sub
```

- **`#v1`**: a URL fragment selects the ref. **`/g/v1/VERSION`** says **`v1`**.
- **`/g/head/VERSION`**: no fragment means the default branch, **`v2`**.
- **`#v2:sub`**: after the colon, a folder in the repository. **`/g/sub`** holds only **`info.txt`**, from `v2`.
- **`/g/kept/.git`**: kept by `--keep-git-dir=true`. The other checkouts have no `.git`: "BuildKit adds the contents of the Git repository to the image excluding the `.git` directory by default" (from the docs).
- **`-rwxr-xr-x /g/v1/run.sh`**: executable in the repository, so 755.
- **`-rw-r--r-- /g/v1/private.txt`**: 644. The file was mode 600 when it was committed, but Git stores only whether a file is executable. "When adding from a Git repository, the permissions bits for files are 644. If a file in the repository has the executable bit set, it will have permissions set to 755. Directories have permissions set to 755" (from the docs).

A tag can be moved to another commit. "For Git sources, the checksum is the commit SHA. It can be the full commit SHA or match on the prefix (1 or more characters)" (from the docs):

```console runnable
$ cat Dockerfile; docker build -q -t site:v1 . >/dev/null && docker run --rm site:v1 cat /srv/VERSION
FROM alpine:3.22
ADD --checksum=09ac641057bf196c636cea46dfc663fcf94758f1 http://localhost:8000/site.git#v1 /srv
v1
```

**`v1`**: the tag still points at `09ac6410…`, so the build went on. The first seven characters:

```console runnable
$ sed -n 2p Dockerfile; docker build -q -t site:v1 . >/dev/null && echo built
ADD --checksum=09ac641 http://localhost:8000/site.git#v1 /srv
built
```

**`built`**. A wrong commit:

```console runnable
$ sed -n 2p Dockerfile; docker build . 2>&1 | tail -n 1
ADD --checksum=0123456 http://localhost:8000/site.git#v1 /srv
ERROR: failed to build: failed to solve: failed to load cache key: expected checksum to match 0123456, got 09ac641057bf196c636cea46dfc663fcf94758f1
```

**`expected checksum to match 0123456, got 09ac641057bf196c636cea46dfc663fcf94758f1`**: the commit the ref points to now, in full. The build stops before anything is copied.

Two more ways to write a Git source:

- An SSH address, such as `ADD git@git.example.com:foo/bar.git /bar`, needs an SSH agent: "To build this Dockerfile, pass the `--ssh` flag to the `docker build` to mount the SSH agent socket to the build" (from the docs).
- The ref and checksum can also go in a query, `?ref=v1&checksum=09ac641`. *Build policies: validating images, Git and downloads* in [[supply-chain-security]] builds with that form.

### No build context

"If you pass a Dockerfile through stdin to the build (`docker build - < Dockerfile`), there is no build context. In this case, you can only use the `ADD` instruction to copy remote files" (from the docs):

```console runnable
$ docker build --progress=plain --no-cache - < Dockerfile 2>&1 | grep -E '^#[0-9]+ [0-9.]+ '
#7 0.165 hello v2
```

**`#7 0.165 hello v2`**: the download worked, with nothing sent from the folder. The same with a local file:

```console runnable
$ docker build - < Dockerfile 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref lkbcaf8myp7a0fbygjixvz7oq::kjcb1iahww3lshs7uysxebizd: "/a.txt": not found
```

**`"/a.txt": not found`**: `a.txt` is in the folder, but the folder was never sent. The other form sends a tar archive on stdin, and its contents become the context:

```console runnable
$ tar -tf ctx.tar; docker build -q -t ctx - < ctx.tar >/dev/null && docker run --rm ctx cat /a.txt
Dockerfile
a.txt
a
```

- **`Dockerfile`**, **`a.txt`**: the archive's entries. "The Dockerfile at the root of the archive and the rest of the archive will be used as the context of the build" (from the docs).
- **`a`**: the image has `a.txt`.

## Where files land

These rules are the same for `ADD` and `COPY`. A context with `a.txt`, `b.txt`, `index.js`, `index.ts`, a file named `arr[0].txt` and a folder `dir`:

```console runnable
$ cat Dockerfile; docker build -q -t dest . >/dev/null && docker run --rm dest sh -c 'ls -ld /abs /absdir /etc/a.txt; find /absdir /w /up /q /br /d -type f | sort'
FROM alpine:3.22
WORKDIR /w
COPY a.txt /abs
COPY a.txt /absdir/
COPY a.txt rel/
COPY ../a.txt /up/
COPY index.?s /q/
COPY arr[[]0].txt /br/
COPY dir/ /d/
COPY a.txt /etc
-rw-r--r--    1 root     root             2 Oct  5 16:07 /abs
drwxr-xr-x    2 root     root          4096 Oct  5 16:07 /absdir
-rw-r--r--    1 root     root             2 Oct  5 16:07 /etc/a.txt
/absdir/a.txt
/br/arr[0].txt
/d/inner.txt
/q/index.js
/q/index.ts
/up/a.txt
/w/rel/a.txt
```

Line by line:

- **`COPY a.txt /abs`**: no trailing slash, so **`/abs`** is a file. "Trailing slashes are significant. For example, `ADD test.txt /abs` creates a file at `/abs`, whereas `ADD test.txt /abs/` creates `/abs/test.txt`" (from the docs).
- **`COPY a.txt /absdir/`**: **`/absdir`** is a directory, created, holding **`a.txt`**.
- **`COPY a.txt rel/`**: a relative destination is under `WORKDIR`, so **`/w/rel/a.txt`**.
- **`COPY ../a.txt /up/`**: the source cannot leave the context. "Specifying a source path with a leading slash or one that navigates outside the build context [...] automatically removes any parent directory navigation (`../`)" (from the docs). `../a.txt` became `a.txt`, with no error.
- **`COPY index.?s /q/`**: `?` matches one character, so both **`index.js`** and **`index.ts`**. Matching follows Go's `filepath.Match`.
- **`COPY arr[[]0].txt /br/`**: `[` starts a character class in a pattern. `[[]` is a class holding only `[`, which is how the docs escape it.
- **`COPY dir/ /d/`**: a directory's contents are copied, not the directory itself, so **`/d/inner.txt`**, not `/d/dir/inner.txt`.
- **`COPY a.txt /etc`**: `/etc` already exists as a directory, so the file went inside it, **`/etc/a.txt`**, even without a slash.

Two sources and no trailing slash:

```console runnable
$ cat Dockerfile; docker build -q -t dest . >/dev/null && docker run --rm dest sh -c 'ls -l /multi; cat /multi'
FROM alpine:3.22
COPY a.txt b.txt /multi
-rw-r--r--    1 root     root             2 Oct  5 16:07 /multi
b
```

- **`-rw-r--r-- ... /multi`**: one file, not a directory.
- **`b`**: its content is `b.txt`. `a.txt` was written to `/multi`, then `b.txt` over it.

The docs say "If you specify multiple source files, either directly or using a wildcard, then the destination must be a directory (must end with a slash `/`)". BuildKit v0.33 does not enforce that; it overwrites, with no error. End every multi-file destination with `/`.

A directory onto a file:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM alpine:3.22
COPY a.txt /target
COPY dir /target
ERROR: failed to build: failed to solve: cannot copy to non-directory: /var/lib/docker/buildkit/containerd-overlayfs/cachemounts/buildkit1136925822/target
```

**`cannot copy to non-directory: .../target`**: `/target` is the file `a.txt` from the line before, and a directory's contents cannot go inside a file. The path in the message is BuildKit's working copy of the image on the node.

A file onto a directory with the same name:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM alpine:3.22
RUN mkdir -p /x/a.txt
COPY a.txt /x/
ERROR: failed to build: failed to solve: cannot replace to directory /var/lib/docker/buildkit/containerd-overlayfs/cachemounts/buildkit3575531381/x/a.txt with file
```

**`cannot replace to directory .../x/a.txt with file`**: `/x/a.txt` is a directory, so the file `a.txt` cannot take its place. The docs: "If the source is a file and a directory with the same name exists at the destination, an error is raised."

## COPY's flags

`COPY` has the same two forms as `ADD`. Its options, from the docs, with the first Dockerfile version that has each:

| Option | Dockerfile version | What it does |
| --- | --- | --- |
| `--from` | (any) | Copy from a stage, an image or a named context |
| `--chmod` | 1.2 | Set the mode of the copied files |
| `--chown` | (any) | Set their owner |
| `--link` | 1.4 | Copy into a layer of its own |
| `--parents` | 1.20 | Keep the directories above each source |
| `--exclude` | 1.19 | Leave out matching files |

`--from` is the subject of *Multi-stage builds* in [[buildkit-builds]]. The rest are below; `ADD` accepts `--chmod`, `--chown`, `--link` and `--exclude` with the same meaning.

### --parents

A context with nested files:

```console runnable
$ find . -type f ! -name Dockerfile | sort | tr '\n' ' '; echo
./src/a.txt ./src/top.md ./src/x/b.txt ./src/x/notes.md ./src/x/y/c.txt ./x/a.txt ./x/y/a.txt ./x/y/b.txt ./y/a.txt
```

Four copies, the first three from the docs' examples:

```console runnable
$ cat Dockerfile; docker build -q -t par . >/dev/null && docker run --rm par sh -c 'cat /no_parents/a.txt; find /no_parents /parents /pivot /star -type f | sort'
FROM alpine:3.22
COPY ./x/a.txt ./y/a.txt /no_parents/
COPY --parents ./x/a.txt ./y/a.txt /parents/
COPY --parents ./x/./y/*.txt /pivot/
COPY --parents ./src/**/*.txt /star/
ya
/no_parents/a.txt
/parents/x/a.txt
/parents/y/a.txt
/pivot/y/a.txt
/pivot/y/b.txt
/star/src/a.txt
/star/src/x/b.txt
/star/src/x/y/c.txt
```

- **`ya`**: without `--parents`, `x/a.txt` and `y/a.txt` both went to **`/no_parents/a.txt`**, and the second won. "Without the `--parents` flag specified, any filename collision will fail the Linux `cp` operation with an explicit error message [...], where the Buildkit will silently overwrite the target file at the destination" (from the docs).
- **`/parents/x/a.txt`**, **`/parents/y/a.txt`**: "The `--parents` flag preserves parent directories for `src` entries."
- **`/pivot/y/a.txt`**, **`/pivot/y/b.txt`**: from `./x/./y/*.txt`. The `./` in the middle is a pivot: "only parent directories after it will be preserved". `x` was dropped and `y` kept.
- **`/star/src/...`**: "The `**` wildcard matches any number of path components, including none", so `src/a.txt` matched as well as `src/x/y/c.txt`.

The pivot helps most with `--from`, where sources are absolute paths in another stage: `COPY --from=build --parents /out/./bin/* /usr/` keeps `bin/` but not `/out`.

```command
id: copy-parents
question: "Write the Dockerfile instruction that copies every `services/*/package.json` into `/src/`, keeping each file's directories."
accept:
  - COPY --parents services/*/package.json /src/
pattern: '^COPY --parents services/\*/package\.json /src/?$'
placeholder: COPY …
```

### --exclude

"The `--exclude` flag lets you specify a path expression for files to be excluded. The path expression follows the same format as `<src>`" (from the docs). Four patterns on the same `src/` folder:

```console runnable
$ cat Dockerfile; docker build -q -t par . >/dev/null && docker run --rm par sh -c 'find /ex1 /ex2 /ex3 /ex4 -type f | sort'
FROM alpine:3.22
COPY --exclude=*.md src/ /ex1/
COPY --exclude=x/*.md src/ /ex2/
COPY --exclude=**/*.md src/ /ex3/
COPY --exclude=*.md --exclude=x/y src/ /ex4/
/ex1/a.txt
/ex1/x/b.txt
/ex1/x/notes.md
/ex1/x/y/c.txt
/ex2/a.txt
/ex2/top.md
/ex2/x/b.txt
/ex2/x/y/c.txt
/ex3/a.txt
/ex3/x/b.txt
/ex3/x/y/c.txt
/ex4/a.txt
/ex4/x/b.txt
/ex4/x/notes.md
```

- **`/ex1`**, `*.md`: **`top.md`** is gone, but **`/ex1/x/notes.md`** is there. The pattern is matched against paths inside `src/`, and `*` does not cross a `/`, so it matched only at the top.
- **`/ex2`**, `x/*.md`: the reverse. `x/notes.md` is gone and **`/ex2/top.md`** stayed.
- **`/ex3`**, `**/*.md`: both gone. `**` crosses directories, as in `--parents`.
- **`/ex4`**, `*.md` and `x/y`: "You can specify the `--exclude` option multiple times". A directory pattern leaves out the directory and all it holds, so `x/y/c.txt` is missing.

`--exclude` works per instruction; `.dockerignore`, from *Build context and .dockerignore*, works for the whole build and keeps files from being sent at all.

### --link

"When `--link` is used your source files are copied into an empty destination directory. That directory is turned into a layer that is linked on top of your previous state" (from the docs). The docs' equivalent: `COPY --link /foo /bar` is like building `FROM scratch` + `COPY /foo /bar` on its own, "and merging all the layers of both images together".

That changes two things. First, a plain `COPY` into a symlink and into `/tmp`:

```console runnable
$ cat Dockerfile; docker build -q -t lnk . >/dev/null && docker run --rm lnk sh -c 'ls -ld /app /tmp; ls /srv/real'
FROM alpine:3.22
RUN mkdir /srv/real && ln -s /srv/real /app
COPY a.txt /app/
COPY a.txt /tmp/
lrwxrwxrwx    1 root     root             9 Oct  5 16:12 /app -> /srv/real
drwxrwxrwt    1 root     root          4096 Oct  5 16:12 /tmp
a.txt
```

- **`/app -> /srv/real`**: `/app` is a symlink, and `COPY a.txt /app/` followed it: **`a.txt`** is in `/srv/real`.
- **`drwxrwxrwt ... /tmp`**: `/tmp` kept its mode, 1777, where any user can create files.

The same lines with `--link`:

```console runnable
$ cat Dockerfile; docker build -q -t lnk . >/dev/null && docker run --rm lnk sh -c 'ls -ld /app /tmp; ls /app /srv/real'
FROM alpine:3.22
RUN mkdir /srv/real && ln -s /srv/real /app
COPY --link a.txt /app/
COPY --link a.txt /tmp/
drwxr-xr-x    2 root     root          4096 Oct  5 16:12 /app
drwxr-xr-x    1 root     root          4096 Oct  5 16:12 /tmp
/app:
a.txt

/srv/real:
```

- **`drwxr-xr-x ... /app`**: `/app` is a real directory now, holding **`a.txt`**, and **`/srv/real`** is empty. The linked layer was built with no idea that `/app` was a symlink, and its directory replaced the link. "When using `--link` the `COPY/ADD` commands are not allowed to read any files from the previous state. This means that if in previous state the destination directory was a path that contained a symlink, `COPY/ADD` can not follow it" (from the docs).
- **`drwxr-xr-x ... /tmp`**: `/tmp` lost its 1777 mode, and only root can write in it now. The layer had a `/tmp` directory with the default mode 755, and it replaced the original. "When copying a directory, the existing mode is overridden with the new mode from the copied path. If you need a specific mode for a directory, such as the more permissive `/tmp` directory, you may need to either avoid using `--link`, unroll the copy into its base components, or use `--chmod`" (from the docs).

The gain is in the cache. A Dockerfile with a step that changes, then a plain and a linked copy of the same file:

```console runnable
$ cat Dockerfile; docker build --progress=plain --build-arg V=1 . 2>&1 | grep -E '^#[0-9]+ \[[0-9]' | awk '!seen[$1]++'
FROM alpine:3.22
ARG V=1
RUN echo $V > /v
COPY a.txt /plain/
COPY --link a.txt /linked/
#5 [1/4] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [2/4] RUN echo 1 > /v
#7 [3/4] COPY a.txt /plain/
#8 [4/4] COPY --link a.txt /linked/
```

Built again with `V=2`, so the `RUN` changes:

```console runnable
$ docker build --progress=plain --build-arg V=2 . 2>&1 | grep -E '^#[0-9]+ (\[[0-9]|CACHED)'
#5 [1/4] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 CACHED
#6 [2/4] RUN echo 2 > /v
#7 [3/4] COPY a.txt /plain/
#8 [4/4] COPY --link a.txt /linked/
```

- **`#5 CACHED`**: only the base was reused.
- **`#6`**, **`#7`**, **`#8`**: the `RUN` ran again, and both copies show as steps that ran. The plain output cannot tell them apart.

The raw progress as JSON, one line per step with its digest and whether it came from the cache, built with `V=3`:

```console runnable
$ docker build --progress=rawjson --build-arg V=3 . 2>&1 | jq -rc 'select(.vertexes) | .vertexes[] | select(.completed and (.name|test("COPY|RUN"))) | [.digest[7:19], .name, (.cached // false)] | @tsv' | sort -u
27b4970dd24c	[4/4] LINK COPY --link a.txt /linked/	false
2ac9ef9870d7	[2/4] RUN echo 3 > /v	false
6403ac5fe82b	[4/4] COPY --link a.txt /linked/	true
a31d0323b535	[3/4] COPY a.txt /plain/	false
```

- **`[3/4] COPY a.txt /plain/`**, **`false`**: the plain copy ran again. It copies onto the layer from the `RUN`, so a new `RUN` means a new copy.
- **`[4/4] COPY --link a.txt /linked/`**, **`true`**: the linked copy came from the cache. It copies onto an empty directory, so nothing below it is part of its key.
- **`[4/4] LINK COPY --link a.txt /linked/`**, **`false`**: a second step with the same number, which stacks the cached layer on top of the new ones. That is the only work left, and it copies no files.

The image does not show the difference:

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' $(docker build -q --build-arg V=3 .) | head -n 3
COPY a.txt /linked/ # buildkit
COPY a.txt /plain/ # buildkit
RUN |1 V=3 /bin/sh -c echo $V > /v # buildkit
```

**`COPY a.txt /linked/`**: the history has no trace of `--link`; the layer is an ordinary one. The benefit is larger with a remote cache: "Use `--link` to reuse already built layers in subsequent builds with `--cache-from` even if the previous layers have changed" (from the docs). The docs add that "you can easily rebase your images when the base images receive updates, without having to execute the whole build again": the linked layers do not depend on the base, so they can be put on top of a new one. *Cache backends* in [[multi-platform-and-cache]] uses `--cache-from`.

`--link` and a user name:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM alpine:3.22
COPY --link --chown=nobody a.txt /x/
ERROR: failed to build: failed to solve: invalid user index: -1
```

**`invalid user index: -1`**: a name has to be looked up in an `/etc/passwd`, and the empty directory has none. "When combined with `--link`, files are copied into an empty filesystem, so names can't be resolved and `--chown` must use numeric IDs" (from the docs). The cause in BuildKit is in the `--chown` section below.

### --chmod

"The `--chmod` flag supports octal notation (e.g., `755`, `644`) and symbolic notation (e.g., `+x`, `g=u`)" (from the docs). Symbolic notation came in Dockerfile 1.14. The modes in the context first:

```console runnable
$ find run.sh plain.txt conf | sort | xargs stat -c '%A %n'
drwxr-xr-x conf
-rw-r----- conf/app.conf
drwxr-xr-x conf/sub
-rw-r--r-- conf/sub/s.conf
-rw-r--r-- plain.txt
-rwxr-xr-x run.sh
```

Six copies:

```console runnable
$ cat Dockerfile; docker build -q -t mode . >/dev/null && docker run --rm mode sh -c 'find /o /sym /gu | sort | xargs stat -c "%A %n"'
FROM alpine:3.22
ARG MODE=440
COPY --chmod=755 plain.txt /o/755
COPY --chmod=$MODE plain.txt /o/arg
COPY --chmod=+x plain.txt /o/plusx
COPY --chmod=u=rwX,go=rX conf/ /sym/conf/
COPY --chmod=u=rwX,go=rX run.sh plain.txt /sym/
COPY --chmod=g=u conf/ /gu/
drwxr-xr-x /gu
-rw-rw---- /gu/app.conf
drwxrwxr-x /gu/sub
-rw-rw-r-- /gu/sub/s.conf
drwxr-xr-x /o
-rwxr-xr-x /o/755
-r--r----- /o/arg
-rwxr-xr-x /o/plusx
drwxr-xr-x /sym
drwxr-xr-x /sym/conf
-rw-r--r-- /sym/conf/app.conf
drwxr-xr-x /sym/conf/sub
-rw-r--r-- /sym/conf/sub/s.conf
-rw-r--r-- /sym/plain.txt
-rwxr-xr-x /sym/run.sh
```

- **`/o/755`**: octal. **`-rwxr-xr-x`**.
- **`/o/arg`**: `--chmod=$MODE` with `ARG MODE=440`. Build arguments are replaced in the flag: **`-r--r-----`**.
- **`/o/plusx`**: `+x` added execute for everyone to the file's 644: **`-rwxr-xr-x`**.
- **`/sym/conf/...`**: `u=rwX,go=rX`. "Capital `X` means 'executable only if it's a directory or already executable'" (from the docs). The directory **`sub`** became 755, and **`app.conf`**, which was 640, became **`-rw-r--r--`**: the group gained `r`, others gained `r`, and no `x` was added.
- **`/sym/run.sh`**: the same mode string kept the execute bit, because `run.sh` was already executable: **`-rwxr-xr-x`**. **`/sym/plain.txt`** got **`-rw-r--r--`**. One string gives directories 755, executables 755 and other files 644.
- **`/gu/...`**: `g=u` copies the owner's bits to the group. `app.conf` 640 became **`-rw-rw----`**, `sub` 755 became **`drwxrwxr-x`**, `s.conf` 644 became **`-rw-rw-r--`**.
- **`drwxr-xr-x /o`**, **`/sym`**, **`/sym/conf`**, **`/gu`**: directories that did not exist, made by the copies. They are 755, but for two different reasons, as the next section shows.

"The `--chmod` flag is not supported when building Windows containers" (from the docs).

### The directories a copy creates

A copy creates every missing directory in its destination. The docs do not say what mode or owner those directories get. Six copies into new paths, three of them under `/etc`, where `/etc/fix1` is made first with `mkdir`:

```console runnable
$ cat Dockerfile; docker build -q -t dirs . >/dev/null && docker run --rm dirs sh -c 'find /new1 /new2 /new3 /etc/app /etc/fix1 /etc/fix2 | sort | xargs stat -c "%A %u:%g %n"'
FROM alpine:3.22
RUN adduser -D -u 1000 app && mkdir /etc/fix1
COPY --chmod=640 app.conf /new1/deep/app.conf
COPY --chmod=g=u app.conf /new2/deep/app.conf
COPY --chown=app:app app.conf /new3/deep/app.conf
COPY --chown=app:app --chmod=640 app.conf /etc/app/app.conf
COPY --chown=app:app --chmod=640 app.conf /etc/fix1/app.conf
COPY --chown=app:app --chmod=u=rwX,g=rX,o= app.conf /etc/fix2/app.conf
drw-r----- 1000:1000 /etc/app
-rw-r----- 1000:1000 /etc/app/app.conf
drwxr-xr-x 0:0 /etc/fix1
-rw-r----- 1000:1000 /etc/fix1/app.conf
drwxr-xr-x 1000:1000 /etc/fix2
-rw-r----- 1000:1000 /etc/fix2/app.conf
drw-r----- 0:0 /new1
drw-r----- 0:0 /new1/deep
-rw-r----- 0:0 /new1/deep/app.conf
drwxr-xr-x 0:0 /new2
drwxr-xr-x 0:0 /new2/deep
-rw-rw-r-- 0:0 /new2/deep/app.conf
drwxr-xr-x 1000:1000 /new3
drwxr-xr-x 1000:1000 /new3/deep
-rw-r--r-- 1000:1000 /new3/deep/app.conf
```

- **`drw-r----- 0:0 /new1`** and **`/new1/deep`**: `--chmod=640` was applied to the directories it created, not only to the file. A directory needs `x` to be entered, and 640 has none.
- **`drwxr-xr-x 0:0 /new2`**: a symbolic mode, `g=u`, left the new directories at 755.
- **`drwxr-xr-x 1000:1000 /new3`**: `--chown` owns the new directories too.
- **`drw-r----- 1000:1000 /etc/app`**: both together. The directory belongs to `app`, but with mode 640 not even its owner can enter it.
- **`drwxr-xr-x 0:0 /etc/fix1`**: an existing directory is not changed. Only the file got `1000:1000` and 640.
- **`drwxr-xr-x 1000:1000 /etc/fix2`**: the symbolic `u=rwX,g=rX,o=` gave the file 640 and left the new directory at 755.

The user `app` reading each file:

```console runnable
$ for d in app fix1 fix2; do docker run --rm -u app dirs cat /etc/$d/app.conf; done
cat: can't open '/etc/app/app.conf': Permission denied
listen=8080
listen=8080
```

**`Permission denied`** for `/etc/app/app.conf`, although the file is `app`'s and readable by it: the directory above it cannot be entered. The other two work. The rule comes from the copy code that BuildKit uses (from the source, `tonistiigi/fsutil`, `copy/copy.go`):

```go
	ensureDstPath := dst
	if d, f := filepath.Split(dst); f != "" && f != "." {
		ensureDstPath = d
	}
	if ensureDstPath != "" {
		ensureDstPath, err := fs.RootPath(dstRoot, ensureDstPath)
		if err != nil {
			return err
		}
		perm := defaultDirectoryMode
		if ci.Mode != nil {
			perm = *ci.Mode
		}
		if createdDirs, err := MkdirAll(ensureDstPath, os.FileMode(perm), ci.Chown, ci.Utime); err != nil {
			return err
		} else {
			defer fixCreatedParentDirs(createdDirs, ci.Utime)
		}
```

`ensureDstPath` is the destination's directory. `perm` starts as the default, 0755, and becomes `ci.Mode` when there is one. `ci.Mode` holds an octal `--chmod`; a symbolic one goes to `ci.ModeStr` and never reaches `perm`. `MkdirAll` creates the missing directories with that mode and with `ci.Chown`, the `--chown` owner. Root ignores directory permissions, so a build that only tests as root never notices; the container's user does.

Three safe ways: create the directory first (`/etc/fix1`), use a symbolic mode with `X` (`/etc/fix2`), or copy into a directory that already exists.

### --chown

"Sets ownership of copied files. Without this flag, files are created with UID and GID of 0" (from the docs). Eleven forms, on an image where the build adds a user `app` (1000) and a group `web` (2000):

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache -t own . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ '; docker run --rm own sh -c 'cd /c && stat -c "%u:%g %A %n" *'
FROM alpine:3.22
RUN adduser -D -u 1000 app && addgroup -g 2000 web && grep -E '^(bin|app):' /etc/passwd
COPY --chown=bin plain.txt /c/bin
COPY --chown=bin: plain.txt /c/bin-colon
COPY --chown=1 plain.txt /c/1
COPY --chown=10:11 plain.txt /c/10-11
COPY --chown=app plain.txt /c/app
COPY --chown=1000: plain.txt /c/1000-colon
COPY --chown=app:web plain.txt /c/app-web
COPY --chown=55:web plain.txt /c/55-web
COPY --chown=app:web --chmod=600 plain.txt /c/both
COPY --chown=ghost plain.txt /c/ghost
COPY --chown=app:ghosts plain.txt /c/app-ghosts
#6 0.068 bin:x:1:1:bin:/bin:/sbin/nologin
#6 0.068 app:x:1000:1000::/home/app:/bin/sh
1:1 -rw-r--r-- 1
10:11 -rw-r--r-- 10-11
1000:0 -rw-r--r-- 1000-colon
55:2000 -rw-r--r-- 55-web
1000:1000 -rw-r--r-- app
1000:1000 -rw-r--r-- app-ghosts
1000:2000 -rw-r--r-- app-web
1:1 -rw-r--r-- bin
1:0 -rw-r--r-- bin-colon
1000:2000 -rw------- both
0:0 -rw-r--r-- ghost
```

The lines from `/etc/passwd` first: **`bin:x:1:1`** is UID 1 with primary group 1; **`app:x:1000:1000`** is UID 1000 with primary group 1000. Then each file:

- **`bin`** → **`1:1`**: a name alone takes the user's primary group from `/etc/passwd`.
- **`bin-colon`** → **`1:0`**: `--chown=bin:`, with a colon and no group, gave group **0**, root's.
- **`1`** → **`1:1`**: a number alone is used for both. "A numeric UID uses the same numeric value for the GID, without looking up `/etc/passwd`."
- **`10-11`** → **`10:11`**: numbers that exist nowhere in the image work.
- **`app`** → **`1000:1000`** and **`app-web`** → **`1000:2000`**: names, looked up in the image.
- **`1000-colon`** → **`1000:0`**: `--chown=1000:` gave group **0** as well.
- **`55-web`** → **`55:2000`**: a number and a name mix.
- **`both`** → **`1000:2000 -rw-------`**: `--chown` and `--chmod` together.
- **`ghost`** → **`0:0`**: no user `ghost` exists, and the build went on with root.
- **`app-ghosts`** → **`1000:1000`**: no group `ghosts` exists, and the group stayed the user's.

Three of these go against the docs, which say:

> If you omit the group, either as `--chown=<user>` or `--chown=<user>:`, a username uses the primary GID from its `/etc/passwd` entry. A numeric UID uses the same numeric value for the GID, without looking up `/etc/passwd`. For example, `--chown=1000:` sets both the UID and GID to 1000, even if that user's primary GID in `/etc/passwd` is different.

> When using names instead of numeric IDs, BuildKit resolves them using `/etc/passwd` and `/etc/group` in the container's root filesystem. If these files are missing or don't contain the specified names, the build fails.

With BuildKit v0.33, `bin:` and `1000:` give group 0, and unknown names do not fail. The source explains all three. The flag is split at the colon (from the source, `client/llb/fileop.go`):

```go
func WithUser(name string) ChownOption {
	opt := ChownOpt{}

	parts := strings.SplitN(name, ":", 2)
	for i, v := range parts {
		switch i {
		case 0:
			uid, err := parseUID(v)
			if err != nil {
				opt.User = &UserOpt{Name: v}
			} else {
				opt.User = &UserOpt{UID: uid}
			}
		case 1:
			gid, err := parseUID(v)
			if err != nil {
				opt.Group = &UserOpt{Name: v}
			} else {
				opt.Group = &UserOpt{UID: gid}
			}
		}
	}

	return opt
}
```

For `bin:`, `parts` is `["bin", ""]`. The empty group is not a number, so it becomes a group with the name `""`. When the step is encoded, an empty name is written as a number:

```go
func (up *UserOpt) marshal(base pb.InputIndex) *pb.UserOpt {
	if up == nil {
		return nil
	}
	if up.Name != "" {
		return &pb.UserOpt{User: &pb.UserOpt_ByName{ByName: &pb.NamedUserOpt{
			Name: up.Name, Input: int64(base),
		}}}
	}
	return &pb.UserOpt{User: &pb.UserOpt_ByID{ByID: uint32(up.UID)}}
}
```

`up.Name` is empty, so the group is sent as the ID `up.UID`, which was never set: **0**. Names are then looked up when the step runs (from the source, `solver/llbsolver/ops/user_linux.go`):

```go
			users, err := user.ParsePasswdFilter(ufile, func(uu user.User) bool {
				return uu.Name == u.ByName.Name
			})
			if err != nil {
				return nil, err
			}

			if len(users) > 0 {
				us.UID = users[0].Uid
				us.GID = users[0].Gid
			}
```

When no line of `/etc/passwd` matches, `users` is empty and `us` keeps its zero values, UID 0 and GID 0, with no error. The group lookup works the same way: no match, no change. That is `ghost` and `app-ghosts`.

`--chown=bin:` written by someone who trusted the docs gives root's group. Write the group out, `--chown=app:app`, or use numbers, `--chown=1000:1000`.

Without any filesystem below, a name fails:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM scratch
COPY --chown=bin plain.txt /c
ERROR: failed to build: failed to solve: invalid user index: -1
```

**`invalid user index: -1`**: `FROM scratch` has no files, so there is no `/etc/passwd` to read (from the source, `solver/llbsolver/ops/file.go`):

```go
		loadUser := func(ctx context.Context, uopt *pb.UserOpt) (fileoptypes.Mount, error) {
			if uopt == nil {
				return nil, nil
			}
			switch u := uopt.User.(type) {
			case *pb.UserOpt_ByName:
				var m fileoptypes.Mount
				if u.ByName.Input < 0 {
					return nil, errors.Errorf("invalid user index: %d", u.ByName.Input)
				}
				inp, err := s.getInput(ctx, int(u.ByName.Input), inputs, actions, g)
				if err != nil {
					return nil, err
				}
```

`Input` says which of the step's inputs is the filesystem that holds `/etc/passwd`, and `-1` means none: `scratch`, or the empty directory of `--link`. Numbers need no lookup and work on both. "The `--chown` flag is not supported when building Windows containers" (from the docs).

## RUN's other flags

*RUN, ENV, ARG, LABEL, EXPOSE* covered `RUN`, and `RUN --mount` has its own lessons in [[buildkit-builds]], *RUN cache, bind and tmpfs mounts* and *Build secrets*. Three more flags change where a step runs.

### --network

"`RUN --network` allows control over which networking environment the command is run in" (from the docs). The types are `default`, `none` and `host`:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ '
FROM alpine:3.22
RUN --network=none ip -4 -o addr | awk '{print "none:", $2, $4}'
RUN ip -4 -o addr | awk '{print "default:", $2, $4}'
#5 0.028 none: lo 127.0.0.1/8
#6 0.085 default: lo 127.0.0.1/8
#6 0.085 default: eth0 172.17.0.2/16
```

- **`none: lo 127.0.0.1/8`**: with `--network=none` the step has loopback only. "The command is run with no network access (`lo` is still available, but is isolated to this process)" (from the docs).
- **`default: eth0 172.17.0.2/16`**: without the flag, the step is on Docker's default bridge network, with an address from `172.17.0.0/16`.

`--network=none` proves a step needs nothing from outside. The docs' example installs Python packages from a folder of wheels with `pip install --find-links wheels`; with no network, `pip` can only use those.

`host` puts the step in the node's own network namespace, where Docker's `docker0` bridge lives:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
FROM alpine:3.22
RUN --network=host ip -o link show docker0 | cut -d" " -f2
ERROR: failed to build: failed to solve: failed to load LLB: network.host is not allowed
```

**`network.host is not allowed`**: `host` is an entitlement, a privilege the build must ask for. "The use of `--network=host` is protected by the `network.host` entitlement" (from the docs). With `--allow`:

```console runnable
$ docker build --progress=plain --no-cache --allow network.host . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
#5 0.026 docker0:
```

**`docker0:`**: the step sees the host's interfaces. Docker's builder grants `network.host` when a build asks; a standalone BuildKit also needs `--allow-insecure-entitlement network.host` when it starts.

Any other type:

```console runnable
$ docker build . 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: invalid network mode "bridge"
```

**`invalid network mode "bridge"`**: the parser accepts only the three types. Each becomes a mode of the step (from the source, `dockerfile2llb/convert_runnetwork.go`):

```go
	switch network {
	case instructions.NetworkDefault:
		return nil, nil
	case instructions.NetworkNone:
		return llb.Network(pb.NetMode_NONE), nil
	case instructions.NetworkHost:
		return llb.Network(pb.NetMode_HOST), nil
	default:
		return nil, errors.Errorf("unsupported network mode %q", network)
	}
```

`default` returns no option at all; it is the same as leaving the flag out.

### --security

"With `--security=insecure`, the builder runs the command without sandbox in insecure mode, which allows to run flows requiring elevated privileges (e.g. containerd). This is equivalent to running `docker run --privileged`" (from the docs). The docs' check reads the capabilities of the step's process:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
FROM alpine:3.22
RUN grep CapEff /proc/self/status
RUN --security=insecure grep CapEff /proc/self/status
ERROR: failed to build: failed to solve: failed to load LLB: security.insecure is not allowed
```

**`security.insecure is not allowed`**: an entitlement again, and the whole build was refused before the first step. Asked with `--allow`:

```console runnable
$ docker build --progress=plain --no-cache --allow security.insecure . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
ERROR: failed to build: failed to solve: granting entitlement security.insecure is not allowed by build daemon configuration
```

**`granting entitlement security.insecure is not allowed by build daemon configuration`**: unlike `network.host`, Docker's daemon refuses this one unless its configuration allows it. The setting is `builder.entitlements.security-insecure` in `daemon.json`. With it, and the daemon restarted:

```console runnable
$ jq -c .builder /etc/docker/daemon.json; docker build --progress=plain --no-cache --allow security.insecure . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
{"entitlements":{"security-insecure":true}}
#5 0.059 CapEff:	00000000a80425fb
#6 0.078 CapEff:	000001ffffffffff
```

- **`{"entitlements":{"security-insecure":true}}`**: the daemon's `builder` setting.
- **`#5 ... CapEff: 00000000a80425fb`**: the plain `RUN`. Each bit of `CapEff` is a capability the process can use; `a80425fb` is Docker's default set, which *Capabilities and privileges* in [[security]] decodes.
- **`#6 ... CapEff: 000001ffffffffff`**: the insecure step has every capability this kernel knows, bits 0 to 40. The docs' example shows `0000003fffffffff`, from a kernel with fewer capabilities.

The test put `daemon.json` back afterwards. "Default sandbox mode can be activated via `--security=sandbox`, but that is no-op" (from the docs).

### --device

"`RUN --device` allows build to request CDI devices to be available to the build step" (from the docs). CDI, the Container Device Interface, describes a device in a YAML or JSON file: which device nodes, mounts and environment variables a container needs to use it. The node has no GPU, so the test writes the docs' example with three devices that each set one variable:

```console runnable
$ cat /etc/cdi/vendor1.yaml; docker info --format '{{json .CDISpecDirs}} {{json .DiscoveredDevices}}'
cdiVersion: "0.6.0"
kind: "vendor1.com/device"
devices:
  - name: foo
    containerEdits:
      env:
        - FOO=injected
  - name: bar
    annotations:
      org.mobyproject.buildkit.device.class: class1
    containerEdits:
      env:
        - BAR=injected
  - name: baz
    annotations:
      org.mobyproject.buildkit.device.class: class1
    containerEdits:
      env:
        - BAZ=injected
["/etc/cdi","/var/run/cdi"] [{"Source":"cdi","ID":"vendor1.com/device=bar"},{"Source":"cdi","ID":"vendor1.com/device=baz"},{"Source":"cdi","ID":"vendor1.com/device=foo"}]
```

- **`kind: "vendor1.com/device"`**: the vendor and class. A device is named `vendor1.com/device=foo`.
- **`containerEdits`**: what using the device changes in the container. Here only `env`.
- **`org.mobyproject.buildkit.device.class: class1`**: an annotation that puts `bar` and `baz` in a class BuildKit can request by name.
- **`["/etc/cdi","/var/run/cdi"]`**: the folders Docker reads specs from.
- **`DiscoveredDevices`**: Docker found the file without a restart and lists all three.

A build that asks for `foo`:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
FROM alpine:3.22
RUN --device=vendor1.com/device=foo env | grep -E "^(FOO|BAR|BAZ)="
ERROR: failed to build: failed to solve: failed to load LLB: device vendor1.com/device=foo is requested by the build but not allowed
```

**`device vendor1.com/device=foo is requested by the build but not allowed`**: `device` is an entitlement too. "The use of `--device` is protected by the `device` entitlement" (from the docs). With `--allow device`:

```console runnable
$ docker build --progress=plain --no-cache --allow device . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
#5 0.059 FOO=injected
```

**`FOO=injected`**: the device's edit was applied to the step. The ways to name a device, one build each:

```console runnable
$ for f in Dockerfile.*; do printf '%-34s ' $(sed -n 's/^RUN --device=\([^ ]*\).*/\1/p' $f); docker build --allow device --progress=plain --no-cache -f $f . 2>&1 | grep -E '^#5 [0-9.]+ |^ERROR' | sed -e 's/^#5 [0-9.]* //' -e 's/^ERROR: .*: CDI/ERROR: ...: CDI/'; done
class1                             BAR=injected BAZ=injected
vendor1.com/device                 BAR=injected
vendor1.com/device=*               BAR=injected BAZ=injected FOO=injected
vendor1.com/device=foo             FOO=injected
vendor1.com/device=nope
vendor1.com/device=nope,required   ERROR: ...: CDI device injection failed: required device "vendor1.com/device=nope" is not registered
```

- **`class1`** → **`BAR`**, **`BAZ`**: every device with that class annotation.
- **`vendor1.com/device`** → **`BAR`**: "request the first device found for this vendor" (from the docs). The first was `bar`, not `foo`.
- **`vendor1.com/device=*`** → all three.
- **`vendor1.com/device=foo`** → **`FOO`**.
- **`vendor1.com/device=nope`** → nothing, and the build passed. A missing device is skipped.
- **`vendor1.com/device=nope,required`** → **`required device "vendor1.com/device=nope" is not registered`**: `required` fails the build when the device is missing.

The syntax is `RUN --device=name,[required]`, and the frontend marks every device optional unless it says `required` (from the source, `dockerfile2llb/convert_rundevice.go`):

```go
	for _, device := range instructions.GetDevices(c) {
		deviceOpts := []llb.CDIDeviceOption{
			llb.CDIDeviceName(device.Name),
		}
		if !device.Required {
			deviceOpts = append(deviceOpts, llb.CDIDeviceOptional)
		}
		out = append(out, llb.AddCDIDevice(deviceOpts...))
	}
```

A spec can let builds use its devices without `--allow`. "To automatically allow all devices registered in the CDI specification, you can set the `org.mobyproject.buildkit.device.autoallow` annotation" (from the docs):

```console runnable
$ tail -n 2 /etc/cdi/vendor1.yaml; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |ERROR'
annotations:
  org.mobyproject.buildkit.device.autoallow: true
#5 0.050 FOO=injected
```

**`FOO=injected`**, with no `--allow device`. The same spec works for containers, with `docker run --device`:

```console runnable
$ docker run --rm --device vendor1.com/device=foo alpine:3.22 sh -c 'echo $FOO'
injected
```

**`injected`**. The test removed the spec at the end. The docs' larger example runs `llama.cpp` on an NVIDIA GPU with `RUN --device=nvidia.com/gpu=all`.

## SHELL

"The `SHELL` instruction allows the default shell used for the shell form of commands to be overridden. The default shell on Linux is `["/bin/sh", "-c"]`" (from the docs). The common reason on Linux is `pipefail`:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ |^ERROR'
FROM alpine:3.22
RUN false | echo piped; echo "status $?"
SHELL ["/bin/ash", "-eo", "pipefail", "-c"]
RUN false | echo piped; echo "status $?"
#5 0.055 piped
#5 0.055 status 0
#6 0.086 piped
ERROR: failed to build: failed to solve: process "/bin/ash -eo pipefail -c false | echo piped; echo \"status $?\"" did not complete successfully: exit code: 1
```

- **`#5 ... status 0`**: in the first `RUN`, `false` failed, but a pipe's status is the status of its last command, `echo`. The step passed.
- **`SHELL ["/bin/ash", "-eo", "pipefail", "-c"]`**: `pipefail` makes a pipe fail when any command in it fails, and `-e` stops the script at the first failure.
- **`#6 ... piped`**, then **`exit code: 1`**: the second `RUN` printed `piped`, but the pipe failed, `-e` stopped the script before `echo "status $?"`, and the build stopped. The step's command in the error shows the new shell: **`/bin/ash -eo pipefail -c false | echo piped; ...`**.

`SHELL` changes every shell-form instruction after it, not only `RUN`:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache -t sh1 . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ '; docker image inspect sh1 --format '{{json .Config.Shell}} {{json .Config.Cmd}} {{json .Config.Entrypoint}}'
FROM alpine:3.22
SHELL ["/bin/sh", "-xc"]
RUN echo build
CMD echo run
ENTRYPOINT echo entry
#5 0.063 + echo build
#5 0.063 build
["/bin/sh","-xc"] ["/bin/sh","-xc","echo run"] ["/bin/sh","-xc","echo entry"]
```

- **`+ echo build`**: `-x` prints each command before running it, so the `RUN` traced itself.
- **`["/bin/sh","-xc"]`**: the image's `Config.Shell`.
- **`["/bin/sh","-xc","echo run"]`** and **`["/bin/sh","-xc","echo entry"]`**: `CMD` and `ENTRYPOINT` in shell form were stored with the new shell in front.

`Config.Shell` is part of the image, so images built on it inherit it:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ [0-9.]+ '
FROM sh1
RUN echo child
#5 0.075 + echo child
#5 0.075 child
```

**`+ echo child`**: this Dockerfile has no `SHELL`, and its `RUN` was still traced. `SHELL` "can appear multiple times. Each `SHELL` instruction overrides all previous `SHELL` instructions, and affects all subsequent instructions" (from the docs). A base image that sets `SHELL` changes the meaning of every shell-form line built on it.

Shell form for `SHELL` itself:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM alpine:3.22
SHELL /bin/sh -c
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: SHELL requires the arguments to be in JSON form
```

**`SHELL requires the arguments to be in JSON form`**. On Windows, `SHELL` switches between `cmd` and `powershell`; *Windows Dockerfiles* in [[windows-containers]] has examples.

## VOLUME

"The `VOLUME` instruction creates a mount point with the specified name and marks it as holding externally mounted volumes from native host or other containers" (from the docs). Three forms, and a write after the first:

```console runnable
$ cat Dockerfile; docker build -q -t vol . >/dev/null && docker image inspect vol --format '{{json .Config.Volumes}}'
FROM alpine:3.22
RUN mkdir /myvol && echo "hello world" > /myvol/greeting
VOLUME /myvol
RUN echo "after" > /myvol/later
VOLUME ["/a", "/b"]
VOLUME /c /d
{"/a":{},"/b":{},"/c":{},"/d":{},"/myvol":{}}
```

**`{"/a":{},"/b":{},"/c":{},"/d":{},"/myvol":{}}`**: the image's `Config.Volumes`. The JSON array and the space-separated list both declared two paths. Nothing else happened at build time: no volume exists yet.

A container from it:

```console runnable
$ docker run --name volc vol ls /myvol; docker inspect volc --format '{{range .Mounts}}{{.Destination}} {{.Type}} {{.Name | printf "%.12s"}}{{println}}{{end}}'
greeting
later
/a volume 8007f90c9f26
/b volume 444eef3c6bf3
/c volume d04d1cd61b4f
/d volume 4b90cbcb8b70
/myvol volume 1657a6ed1bad
```

- **`greeting`**, **`later`**: the volume was filled from the image. "The `docker run` command initializes the newly created volume with any data that exists at the specified location within the base image" (from the docs).
- **`later`** was written by a `RUN` after the `VOLUME` line. "If any build steps change the data within the volume after it has been declared, those changes will be discarded when using the legacy builder. When using Buildkit, the changes will instead be kept" (from the docs).
- **`/a volume 8007f90c9f26`** and four more: five anonymous volumes, one per path, named by long random IDs (cut to 12 characters here).

Removed with `-v`:

```console runnable
$ docker rm -v volc >/dev/null; docker volume ls -q | wc -l
0
```

**`0`**: `docker rm -v` removed the five volumes with the container. Without `-v`, every container from this image leaves five volumes behind.

The JSON form needs double quotes:

```console runnable
$ cat Dockerfile; docker build -q -t vol2 . >/dev/null && docker image inspect vol2 --format '{{json .Config.Volumes}}'; docker run --rm vol2 ls -d '/[/data]'
FROM alpine:3.22
VOLUME ['/data']
{"[/data]":{}}
/[/data]
```

- **`{"[/data]":{}}`**: with single quotes, `['/data']` is not JSON, so it was read as shell form. The quotes were removed and the brackets kept.
- **`/[/data]`**: the container got a volume at a directory named `[`, holding `data]`. "You must enclose words with double quotes (`"`) rather than single quotes (`'`)" (from the docs).

One more rule: "you can't mount a host directory from within the Dockerfile. The `VOLUME` instruction does not support specifying a `host-dir` parameter. You must specify the mountpoint when you create or run the container" (from the docs). *Anonymous volumes and cleanup* in [[storage]] follows these volumes further.

```quiz
id: volume-anon
question: "An image declares `VOLUME /var/lib/app`. You run it ten times with `docker run -d img`, then remove the containers with `docker rm -f`. What is left?"
options:
  - text: "Ten anonymous volumes, one per container"
    correct: true
  - text: "Nothing: volumes declared by an image are removed with the container"
    why: "Only docker rm -v, or --rm, removes a container's anonymous volumes."
  - text: "One volume, shared by all ten containers"
    why: "Each container gets its own anonymous volume."
  - text: "Ten bind mounts of /var/lib/app on the host"
    why: "VOLUME creates volumes, not bind mounts."
explain: "docker volume prune removes unused anonymous volumes."
```

## STOPSIGNAL, HEALTHCHECK and MAINTAINER

### STOPSIGNAL

"The `STOPSIGNAL` instruction sets the system call signal that will be sent to the container to exit. This signal can be a signal name in the format `SIG<NAME>`, for instance `SIGKILL`, or an unsigned number that matches a position in the kernel's syscall table, for instance `9`. The default is `SIGTERM` if not defined" (from the docs). An image whose program says which signal it got:

```console runnable
$ cat Dockerfile; docker build -q -t sig . >/dev/null && docker image inspect sig --format '{{.Config.StopSignal}}'
FROM alpine:3.22
STOPSIGNAL SIGUSR1
COPY --chmod=755 <<'EOF' /run.sh
#!/bin/sh
trap 'echo "got USR1"; exit 0' USR1
trap 'echo "got TERM"; exit 0' TERM
echo ready
while :; do sleep 1; done
EOF
CMD ["/run.sh"]
SIGUSR1
```

- **`COPY --chmod=755 <<'EOF' /run.sh`**: the script comes from a heredoc, as in *Build checks and heredocs*.
- **`trap '...' USR1`** and **`trap '...' TERM`**: the script prints the signal's name and exits 0.
- **`SIGUSR1`**: the image's `Config.StopSignal`.

`docker stop`:

```console runnable
$ docker run -d --name sig1 sig >/dev/null; sleep 1; docker stop sig1 >/dev/null; docker logs sig1; docker inspect sig1 --format '{{.Config.StopSignal}} {{.State.ExitCode}}'
ready
got USR1
SIGUSR1 0
```

- **`got USR1`**: `docker stop` sent `SIGUSR1`, not `SIGTERM`.
- **`SIGUSR1 0`**: the container's `Config.StopSignal`, copied from the image, and the exit code of the script.

"The image's default stopsignal can be overridden per container, using the `--stop-signal` flag on `docker run` and `docker create`" (from the docs):

```console runnable
$ docker run -d --name sig2 --stop-signal TERM sig >/dev/null; sleep 1; docker stop sig2 >/dev/null; docker logs sig2; docker inspect sig2 --format '{{.Config.StopSignal}} {{.State.ExitCode}}'
ready
got TERM
TERM 0
```

**`got TERM`**: the container's setting won. Its `Config.StopSignal` is **`TERM`**, as typed.

A number, and a name that does not exist:

```console runnable
$ cat Dockerfile; docker build -q -t sig3 . >/dev/null && docker image inspect sig3 --format '{{.Config.StopSignal}}'
FROM alpine:3.22
STOPSIGNAL 10
10
```

**`10`**: stored as written. 10 is `SIGUSR1` on x86 and arm Linux.

```console runnable
$ docker build . 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: invalid signal: SIGFOO
```

**`invalid signal: SIGFOO`**: the build checks the name.

"`STOPSIGNAL` applies to the signal sent by `docker stop` (and by the Docker daemon when stopping a container). It does not affect signals sent by keyboard shortcuts such as Ctrl+C, which sends `SIGINT` directly to the process regardless of the `STOPSIGNAL` setting" (from the docs). *PID 1, init, and graceful shutdown* in [[production]] handles signals in real programs.

### HEALTHCHECK and MAINTAINER

`HEALTHCHECK` tells Docker how to test that a container still works. *Healthchecks* in [[production]] runs it in full; here is what it stores, next to `MAINTAINER`:

```console runnable
$ cat Dockerfile; docker build -q -t hc . >/dev/null && docker image inspect hc --format '{{.Author}} {{json .Config.Healthcheck}}'
FROM alpine:3.22
MAINTAINER lab@example.com
HEALTHCHECK --interval=5s --timeout=2s --start-period=10s --start-interval=1s --retries=2 CMD test -f /tmp/ok
CMD ["sleep", "60"]
lab@example.com {"Test":["CMD-SHELL","test -f /tmp/ok"],"Interval":5000000000,"Timeout":2000000000,"StartPeriod":10000000000,"StartInterval":1000000000,"Retries":2}
```

- **`lab@example.com`**: `MAINTAINER` set the image's `Author` field. It is deprecated; the build check `MaintainerDeprecated` warns about it, and a label replaces it: `LABEL org.opencontainers.image.authors="lab@example.com"`.
- **`"Test":["CMD-SHELL","test -f /tmp/ok"]`**: the command, run through the shell.
- **`"Interval":5000000000`**: the options in nanoseconds: `5s` between checks, a `2s` timeout, a `10s` start period, checks every `1s` during the start period, and **`"Retries":2`** failures before the container is unhealthy.

An image inherits its base's health check. `HEALTHCHECK NONE` turns it off:

```console runnable
$ cat Dockerfile; docker build -q -t hc2 . >/dev/null && docker image inspect hc2 --format '{{json .Config.Healthcheck}}'
FROM hc
HEALTHCHECK NONE
{"Test":["NONE"]}
```

**`{"Test":["NONE"]}`**: the check is replaced by one that does nothing.

## ONBUILD

`ONBUILD` stores an instruction to run in another build: "The trigger will be executed in the context of the downstream build, as if it had been inserted immediately after the `FROM` instruction in the downstream Dockerfile" (from the docs). A base image for applications:

```console runnable
$ cat Dockerfile; docker build --progress=plain -t lab/base:1 . 2>&1 | grep -E '^#[0-9]+ \[[0-9]' | awk '!seen[$1]++'; docker image inspect lab/base:1 --format '{{json .Config.OnBuild}}'
FROM alpine:3.22
RUN mkdir -p /app/src
ONBUILD COPY . /app/src
ONBUILD RUN ls /app/src > /app/manifest.txt && echo "trigger ran in $(pwd)"
WORKDIR /app
#4 [1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [2/3] RUN mkdir -p /app/src
#6 [3/3] WORKDIR /app
["COPY . /app/src","RUN ls /app/src > /app/manifest.txt && echo \"trigger ran in $(pwd)\""]
```

- **`#4`** to **`#6`**: only `FROM`, `RUN` and `WORKDIR` ran. "The instruction doesn't otherwise affect the current build."
- **`["COPY . /app/src","RUN ls /app/src > ..."]`**: the triggers, stored in the image's `Config.OnBuild`.

An application built on it, with its own context of a `Dockerfile` and `hello.txt`:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache -t lab/child . 2>&1 | grep -E '^#[0-9]+ (\[[0-9]|[0-9.]+ )' | awk '!seen[$0]++'; docker image inspect lab/child --format '{{json .Config.OnBuild}}'
FROM lab/base:1
RUN cat /app/manifest.txt
#4 [1/2] FROM docker.io/lab/base:1@sha256:e0b2eeaca970e06356b657c05426b840d7ab2e150ffde20ed6f954a36894a547
#6 [2/4] ONBUILD COPY . /app/src
#7 [3/4] ONBUILD RUN ls /app/src > /app/manifest.txt && echo "trigger ran in $(pwd)"
#7 0.062 trigger ran in /app
#8 [4/4] RUN cat /app/manifest.txt
#8 0.104 Dockerfile
#8 0.104 hello.txt
null
```

- **`[1/2] FROM docker.io/lab/base:1@sha256:...`**: the `FROM`, numbered as the first of two steps.
- **`[2/4] ONBUILD COPY . /app/src`** and **`[3/4] ONBUILD RUN ...`**: the triggers ran right after `FROM`, in order, and the count became four.
- **`trigger ran in /app`**: they ran with the base's `WORKDIR`.
- **`Dockerfile`**, **`hello.txt`**: the `COPY` trigger copied this build's context, not the base's.
- **`null`**: the child has no triggers. "Triggers are cleared from the final image after being executed."

The child's history:

```console runnable
$ docker history lab/child --format '{{.CreatedBy}}' | head -n 4
RUN /bin/sh -c cat /app/manifest.txt # build…
RUN /bin/sh -c ls /app/src > /app/manifest.t…
COPY . /app/src # buildkit
WORKDIR /app
```

**`COPY . /app/src`** and **`RUN /bin/sh -c ls /app/src ...`**: the triggers became ordinary layers of the child, without the word `ONBUILD`. Building on the child:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ (\[[0-9]|[0-9.]+ )' | awk '!seen[$0]++'
FROM lab/child
RUN ls /app/src
#4 [1/2] FROM docker.io/lab/child:latest@sha256:45781a568461a0e058934d7088949baa0e521191dcb18a148f1e3f14ca496520
#5 [2/2] RUN ls /app/src
#5 0.067 Dockerfile
#5 0.067 hello.txt
```

**`[2/2] RUN ls /app/src`**: no trigger ran. **`Dockerfile`** and **`hello.txt`** are the files the child copied. "They aren't inherited by 'grand-children' builds" (from the docs).

What a trigger cannot be:

```console runnable
$ for n in 1 2 3; do sed -n 2p Dockerfile.$n; docker build -f Dockerfile.$n . 2>&1 | tail -n 1; done
ONBUILD ONBUILD RUN true
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: Chaining ONBUILD via `ONBUILD ONBUILD` isn't allowed
ONBUILD FROM alpine
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: FROM isn't allowed as an ONBUILD trigger
ONBUILD MAINTAINER me
ERROR: failed to build: failed to solve: dockerfile parse error on line 2: MAINTAINER isn't allowed as an ONBUILD trigger
```

- **`Chaining ONBUILD via ONBUILD ONBUILD isn't allowed`**
- **`FROM isn't allowed as an ONBUILD trigger`**
- **`MAINTAINER isn't allowed as an ONBUILD trigger`**

All three are parse errors in the base's own build. A trigger that fails:

```console runnable
$ cat Dockerfile; docker build --progress=plain . 2>&1 | grep -E '^#[0-9]+ \[[0-9]|ERROR' | awk '!seen[$0]++'
FROM lab/fail
RUN echo never
#4 [1/2] FROM docker.io/lab/fail:latest@sha256:9b06f04e5bfc76672be162d615088112fb9988e8de7313102dd8f74fe2bcf845
#5 [2/3] ONBUILD RUN exit 3
#5 ERROR: process "/bin/sh -c exit 3" did not complete successfully: exit code: 3
ERROR: failed to build: failed to solve: process "/bin/sh -c exit 3" did not complete successfully: exit code: 3
```

**`[2/3] ONBUILD RUN exit 3`**, then the error: "If any of the triggers fail, the `FROM` instruction is aborted which in turn causes the build to fail" (from the docs). `RUN echo never` did not run.

Since Dockerfile 1.11 a trigger can copy from a stage. "If the source of `from` is a build stage, the stage must be defined in the Dockerfile where `ONBUILD` gets triggered" (from the docs). A base with `ONBUILD COPY --from=build /out /out`, used without a stage called `build`:

```console runnable
$ cat Dockerfile; docker build . 2>&1 | tail -n 1
FROM lab/fromstage
ERROR: failed to build: failed to solve: build: failed to resolve source metadata for docker.io/library/build:latest: docker.io/library/build:latest: not found
```

**`failed to resolve source metadata for docker.io/library/build:latest`**: with no stage of that name, `build` was read as an image name, `docker.io/library/build`, and the registry has no such image. With the stage:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache . 2>&1 | grep -E '^#[0-9]+ (\[[a-z0-9]|[0-9.]+ )' | awk '!seen[$0]++'
FROM alpine:3.22 AS build
RUN echo made > /out
FROM lab/fromstage
RUN cat /out
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/lab/fromstage:latest
#3 [internal] load metadata for docker.io/library/alpine:3.22
#4 [internal] load .dockerignore
#5 [build 2/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [stage-1 1/2] FROM docker.io/lab/fromstage:latest@sha256:246e2b49b031f38499db735600fc8e07d3f1696343027802280b837b3d2ed02e
#7 [build 3/2] RUN echo made > /out
#8 [stage-1 2/3] ONBUILD COPY --from=build /out /out
#9 [stage-1 3/3] RUN cat /out
#9 0.074 made
```

- **`[build 2/2] FROM ...`** and **`[build 3/2] RUN echo made > /out`**: the stage `build` ran. Its step numbers are off, `3/2`, because the trigger's step was counted into the other stage.
- **`[stage-1 2/3] ONBUILD COPY --from=build /out /out`**: the trigger copied from this Dockerfile's stage.
- **`made`**: the file arrived.

```quiz
id: onbuild-once
question: "`base` has `ONBUILD COPY . /app/`. `app` is `FROM base`, and `tool` is `FROM app`. Whose build context is copied into /app when `tool` is built?"
options:
  - text: "None: the trigger ran in app's build, and app does not pass it on"
    correct: true
  - text: "tool's, because ONBUILD runs in every descendant"
    why: "Triggers run in the next build only; they are not copied into the child's configuration."
  - text: "base's, stored when base was built"
    why: "ONBUILD stores the instruction, not files."
  - text: "Both app's and tool's"
    why: "The trigger ran once, in app's build."
explain: "/app holds what app's build copied, from app's context."
```

```mistakes
- **A directive after a comment, a blank line or an instruction.** It becomes an ordinary comment, with no warning. Directives go on the very first lines.
- **`ADD` of a URL without `--checksum`.** The build uses whatever the server returns that day, and the server is asked again on every build.
- **Expecting `ADD` to unpack a download.** Only local archives are unpacked; add `--unpack=true` for a URL.
- **Trusting `--checksum` to catch a changed download at once.** The digest is checked when the file is fetched; a cached download is reused, even with `--no-cache`, until the cache is pruned.
- **Several sources into a destination without a trailing `/`.** The build passes and keeps one file, the last; end the destination with `/`.
- **A wildcard `COPY` of files with the same name.** Each overwrites the last; use `--parents`.
- **`--exclude=*.md` to leave out every Markdown file.** `*` does not cross `/`, so files in subdirectories stay; use `**/*.md`.
- **`COPY --link` into `/tmp` or through a symlink.** The linked layer replaces the directory: `/tmp` loses mode 1777, and a symlink becomes a plain directory.
- **`--chown=app:` to get the user's group.** BuildKit gives group 0; write `--chown=app:app`.
- **A misspelled user in `--chown`.** The build passes and the files belong to root; check with `stat` in the image.
- **Names in `--chown` with `--link` or on `scratch`.** There is no `/etc/passwd` to read, and the build fails with `invalid user index: -1`; use numbers.
- **An octal `--chmod` on a path whose directories do not exist.** The new directories get the same mode, 640 say, and no user but root can enter them. Create the directory first, or use a symbolic mode with `X`.
- **Pipes in `RUN` without `pipefail`.** A failed first command goes unnoticed. Set it with `SHELL`, which images built on yours inherit.
- **`VOLUME` with single quotes.** `['/data']` is not JSON, and the volume is created at `/[/data]`.
- **`VOLUME` in an image others build on.** They cannot remove it, and every container makes a new volume, left behind unless removed with `-v`.
- **Expecting `ONBUILD` triggers to reach every descendant.** They run in the next build only.
```

## Practice

```exercise
id: pinned-tool
title: A download you can trust
prompt: |
  Release 1.2 of **tool** is published at `http://localhost:8000/tool-1.2.tar.gz`, with the SHA-256

  `b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a`

  Write a Dockerfile, based on `alpine:3.22`, that downloads it, fails the build if the file is not that one, and unpacks it into `/opt/tool`, so that `/opt/tool/bin/tool` exists. Running the image runs the tool.

  The checker builds it in `~/lab/m04/rest/tool`, then again after changing the file on the server.
file: /home/learner/lab/m04/rest/tool/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
lint:
  - name: Verifies the download
    match: '--checksum=sha256:b8de0b81'
setup: |
  mkdir -p /home/learner/lab/m04/rest/www /home/learner/lab/m04/rest/tool
  echo 'H4sIAAAAAAAC/+3SMQ7CMBBE0a19CmN6EjssOU+CIjkSwhIJ98emjGgdkPivme22mBnneyOVtVmv+s5smx/ui3oVq7KD57IOj/xS/tOY+19Tun21/y5s+u/PvhPb0n91x0NTJrBEM11jsq5swfpTcEYAAAAAAAAAAAAAAAAA/LgX2m/aowAoAAA=' | base64 -d > /home/learner/lab/m04/rest/www/tool-1.2.tar.gz
  docker rm -f files >/dev/null 2>&1
  docker run -d --name files -p 8000:80 -v /home/learner/lab/m04/rest/www:/usr/share/nginx/html:ro nginx:alpine >/dev/null
checks:
  - name: The image runs tool 1.2
    run: cd /home/learner/lab/m04/rest/tool && docker build -q -t tool:1.2 . >/dev/null && docker run --rm tool:1.2
    expect: tool 1.2
  - name: The tool is unpacked into /opt/tool
    run: docker run --rm --entrypoint ls tool:1.2 /opt/tool/bin
    expect: tool
  - name: A changed download fails the build
    run: |-
      cd /home/learner/lab/m04/rest && cp www/tool-1.2.tar.gz /tmp/tool.good && printf x >> www/tool-1.2.tar.gz
      docker builder prune -af >/dev/null
      docker build -q tool >/dev/null 2>&1; r=$?
      cp /tmp/tool.good www/tool-1.2.tar.gz && echo $r
    expect: "1"
solution: |
  FROM alpine:3.22
  ADD --unpack=true --checksum=sha256:b8de0b8166eb6125f91f8bcea9b973a8ecc594156762b75abcdf37204fd2b32a \
      http://localhost:8000/tool-1.2.tar.gz /opt/tool/
  CMD ["/opt/tool/bin/tool"]
```

```task
id: site-from-git
title: A site from a tag
goal: |
  The repository `http://localhost:8000/site.git` has the tags `v1` and `v2`. Build **site:v1** from `alpine:3.22` with the repository's `v1` in `/srv`, including its `.git` directory, and with the build pinned to the commit `v1` points to now. Write the Dockerfile in `~/lab/m04/rest/site`.
hints:
  - "`git ls-remote http://localhost:8000/site.git refs/tags/v1` prints the commit."
  - "`ADD --keep-git-dir=true --checksum=<commit> http://localhost:8000/site.git#v1 /srv`"
setup: |
  rm -rf /home/learner/lab/m04/rest/site /home/learner/lab/m04/rest/www/site.git /tmp/site-work
  mkdir -p /home/learner/lab/m04/rest/www /home/learner/lab/m04/rest/site
  git init -q -b main /tmp/site-work && cd /tmp/site-work
  git config user.email lab@example.com && git config user.name lab
  echo v1 > VERSION && git add VERSION && git commit -qm one && git tag v1
  echo v2 > VERSION && git commit -qam two && git tag v2
  git clone -q --bare /tmp/site-work /home/learner/lab/m04/rest/www/site.git && git -C /home/learner/lab/m04/rest/www/site.git update-server-info
  rm -rf /tmp/site-work
  docker rm -f files >/dev/null 2>&1
  docker run -d --name files -p 8000:80 -v /home/learner/lab/m04/rest/www:/usr/share/nginx/html:ro nginx:alpine >/dev/null
checks:
  - name: site:v1 has v1 in /srv
    run: docker run --rm site:v1 cat /srv/VERSION
    expect: v1
  - name: /srv keeps its .git directory
    run: docker run --rm site:v1 sh -c 'test -f /srv/.git/HEAD && echo kept'
    expect: kept
  - name: The Dockerfile pins the commit of v1
    run: grep -c -e "--checksum=$(git ls-remote http://localhost:8000/site.git refs/tags/v1 | cut -f1)" /home/learner/lab/m04/rest/site/Dockerfile
    expect: "1"
solution: |
  cd /home/learner/lab/m04/rest/site
  commit=$(git ls-remote http://localhost:8000/site.git refs/tags/v1 | cut -f1)
  printf 'FROM alpine:3.22\nADD --keep-git-dir=true --checksum=%s http://localhost:8000/site.git#v1 /srv\n' "$commit" > Dockerfile
  docker build -t site:v1 .
  cd ~
```

```exercise
id: owned-config
title: A config only its user can read
prompt: |
  `~/lab/m04/rest/owned` holds `app.conf` and `start.sh`, which prints the config. Both are mode 644.

  Write a Dockerfile, from `alpine:3.22`, that:

  - adds a user **app** with UID 1000 (`adduser -D -u 1000 app` also makes a group `app`, GID 1000),
  - copies `app.conf` to `/etc/app/app.conf`, owned by `1000:1000` with mode `640`,
  - copies `start.sh` to `/usr/local/bin/start.sh`, executable,
  - runs `start.sh` as `app`.

  Set the owner and the modes with `COPY`'s flags, not with `chown` or `chmod` in a `RUN`. The checker builds the image as **owned:1**.
file: /home/learner/lab/m04/rest/owned/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  RUN adduser -D -u 1000 app
lint:
  - name: Sets the owner in COPY
    match: '--chown='
setup: |
  mkdir -p /home/learner/lab/m04/rest/owned && cd /home/learner/lab/m04/rest/owned
  printf 'listen=8080\n' > app.conf
  printf '#!/bin/sh\nexec cat /etc/app/app.conf\n' > start.sh
  chmod 644 app.conf start.sh
checks:
  - name: app.conf belongs to 1000:1000 with mode 640
    run: cd /home/learner/lab/m04/rest/owned && docker build -q -t owned:1 . >/dev/null && docker run --rm --entrypoint stat owned:1 -c '%u:%g %a' /etc/app/app.conf
    expect: 1000:1000 640
  - name: The image runs as app and prints the config
    run: docker run --rm owned:1
    expect: listen=8080
  - name: No RUN changes owners or modes
    run: grep -cE '^RUN .*(chown|chmod)' /home/learner/lab/m04/rest/owned/Dockerfile
    expect: "0"
solution: |
  FROM alpine:3.22
  RUN adduser -D -u 1000 app && mkdir /etc/app
  COPY --chown=app:app --chmod=640 app.conf /etc/app/app.conf
  COPY --chmod=755 start.sh /usr/local/bin/start.sh
  USER app
  CMD ["/usr/local/bin/start.sh"]
```

```exercise
id: strict-pipe
title: A pipe that cannot hide a failure
prompt: |
  This Dockerfile downloads a release note and keeps a copy. The server is down, and the build still passes, because `tee` succeeds.

  Make the build fail when any command in a pipe fails, for this `RUN` and every later one. Do not change the `RUN` line.
file: /home/learner/lab/m04/rest/pipe/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  RUN wget -qO- http://localhost:9/release.txt | tee /release.txt
lint:
  - name: Keeps the RUN line
    match: 'RUN wget -qO- http://localhost:9/release\.txt \| tee /release\.txt'
setup: |
  mkdir -p /home/learner/lab/m04/rest/pipe
checks:
  - name: The build fails
    run: cd /home/learner/lab/m04/rest/pipe && docker build -q . >/dev/null 2>&1; echo $?
    expect: "1"
  - name: It fails because of pipefail
    run: cd /home/learner/lab/m04/rest/pipe && docker build --progress=plain . 2>&1 | grep -q 'pipefail -c wget' && echo pipefail
    expect: pipefail
  - name: The RUN line is unchanged
    run: grep -c '^RUN wget -qO- http://localhost:9/release.txt | tee /release.txt$' /home/learner/lab/m04/rest/pipe/Dockerfile
    expect: "1"
solution: |
  FROM alpine:3.22
  SHELL ["/bin/sh", "-o", "pipefail", "-c"]
  RUN wget -qO- http://localhost:9/release.txt | tee /release.txt
```

```exercise
id: onbuild-base
title: A base that builds its children
prompt: |
  Write the Dockerfile of **lab/base:1**, from `alpine:3.22`. An application's Dockerfile is then only `FROM lab/base:1`: building it copies the application's build context into `/app`, and running it runs `/app/start.sh`.

  The checker builds your base, then two applications, each with its own `start.sh`.
file: /home/learner/lab/m04/rest/base/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
lint:
  - name: Stores a trigger
    match: '^ONBUILD '
before: |
  for a in one two; do
    mkdir -p /home/learner/lab/m04/rest/apps/$a
    printf 'FROM lab/base:1\n' > /home/learner/lab/m04/rest/apps/$a/Dockerfile
    printf '#!/bin/sh\necho "hello from %s"\n' "$a" > /home/learner/lab/m04/rest/apps/$a/start.sh
    chmod 755 /home/learner/lab/m04/rest/apps/$a/start.sh
  done
checks:
  - name: lab/base:1 builds and stores triggers
    run: cd /home/learner/lab/m04/rest && docker build -q -t lab/base:1 base >/dev/null && docker inspect -f '{{if .Config.OnBuild}}has triggers{{end}}' lab/base:1
    expect: has triggers
  - name: The first application runs its start.sh
    run: cd /home/learner/lab/m04/rest/apps && docker build -q -t lab/one one >/dev/null && docker run --rm lab/one
    expect: hello from one
  - name: The second application runs its own
    run: cd /home/learner/lab/m04/rest/apps && docker build -q -t lab/two two >/dev/null && docker run --rm lab/two
    expect: hello from two
solution: |
  FROM alpine:3.22
  WORKDIR /app
  ONBUILD COPY . /app/
  CMD ["/app/start.sh"]
```
