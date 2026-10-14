---
id: names-tags-and-digests
title: Names, tags, and digests
summary: "Take an image reference apart with the grammar Docker parses it with: registry, path, tag and digest, and how Docker decides that the first part is a registry. Test every naming rule and limit on a real engine, see that a tag is a movable pointer, read index and manifest digests, and pull and run by digest, including a tag and a digest that disagree."
minutes: 30
objectives:
  - Take any image reference apart into registry, path, tag and digest, and predict which first parts Docker treats as a registry host
  - Tell valid names from invalid ones using the separator, tag and length rules
  - Add and move names with `docker tag`, and explain why a tag is only a pointer
  - Read an image's ID, RepoDigests and Descriptor, and tell an index digest from a platform manifest digest
  - Pull and run by digest, predict what a reference with both a tag and a digest uses, and choose between tags and digests
sources:
  - title: docker image tag
    url: https://docs.docker.com/reference/cli/docker/image/tag/
  - title: "docker image pull: pull an image by digest"
    url: https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier
  - title: "docker image ls: digests and tree"
    url: https://docs.docker.com/reference/cli/docker/image/ls/
  - title: "Running containers: image references"
    url: https://docs.docker.com/engine/containers/run/#image-references
  - title: "Build, tag, and publish an image: tagging images"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
resources:
  - title: "distribution/reference"
    url: https://pkg.go.dev/github.com/distribution/reference
    kind: reference
    note: "The Go package that parses every image reference, with the grammar this lesson quotes."
  - title: "OCI image spec: descriptors"
    url: https://github.com/opencontainers/image-spec/blob/main/descriptor.md
    kind: spec
    note: "mediaType, digest and size, and why a digest identifies content."
  - title: "OCI image spec: image index"
    url: https://github.com/opencontainers/image-spec/blob/main/image-index.md
    kind: spec
    note: "The list of per-platform manifests that a multi-platform tag points to."
  - title: "OCI Distribution Specification"
    url: https://github.com/opencontainers/distribution-spec
    kind: spec
    note: "How registries serve tags and digests on the wire."
---

Every `docker run`, `pull`, `push` and `FROM` starts with an **image reference**: a string such as `alpine:3.22`, `localhost:5000/learn/app:1` or `alpine@sha256:5291…`. This lesson takes that string apart with the grammar Docker itself parses it with, tries every rule against a real engine (Docker 29.8.1 with the containerd image store), and then follows the two ways a reference can point at content: a **tag**, which is a name anyone with push rights can move, and a **digest**, which is a hash of the content and can never point anywhere else.

## The grammar

The docs give the short form (from the docs, *docker image tag*):

```bash
[HOST[:PORT]/]NAMESPACE/REPOSITORY[:TAG]
```

```diagram image-reference
```

"For more information on the structure and rules of image naming, refer to the Distribution reference as the canonical definition of the format" (from the docs). That definition is a Go package, `github.com/distribution/reference`, and the CLI and the daemon both parse every reference with it. Its grammar, word for word (from the source, `reference.go`):

```go
//	reference                       := name [ ":" tag ] [ "@" digest ]
//	name                            := [domain '/'] remote-name
//	domain                          := host [':' port-number]
//	host                            := domain-name | IPv4address | \[ IPv6address \]	; rfc3986 appendix-A
//	domain-name                     := domain-component ['.' domain-component]*
//	domain-component                := /([a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9-]*[a-zA-Z0-9])/
//	port-number                     := /[0-9]+/
//	path-component                  := alpha-numeric [separator alpha-numeric]*
//	path (or "remote-name")         := path-component ['/' path-component]*
//	alpha-numeric                   := /[a-z0-9]+/
//	separator                       := /[_.]|__|[-]*/
//
//	tag                             := /[\w][\w.-]{0,127}/
//
//	digest                          := digest-algorithm ":" digest-hex
//	digest-algorithm                := digest-algorithm-component [ digest-algorithm-separator digest-algorithm-component ]*
//	digest-algorithm-separator      := /[+.-_]/
//	digest-algorithm-component      := /[A-Za-z][A-Za-z0-9]*/
//	digest-hex                      := /[0-9a-fA-F]{32,}/ ; At least 128 bit digest value
//
//	identifier                      := /[a-f0-9]{64}/
```

Read it top down:

- **`reference := name [ ":" tag ] [ "@" digest ]`**: a name, then an optional tag after `:`, then an optional digest after `@`. Both can appear at once.
- **`name := [domain '/'] remote-name`**: an optional registry, then a path.
- **`domain := host [':' port-number]`**: a DNS name, an IPv4 address or an IPv6 address in brackets, and an optional port.
- **`path-component := alpha-numeric [separator alpha-numeric]*`**: each `/`-separated part of the path is lowercase letters and digits, joined by separators. A component must start and end with a letter or digit.
- **`separator := /[_.]|__|[-]*/`**: one `_`, one `.`, exactly two `__`, or any number of `-`. Nothing else, and no mixing.
- **`tag := /[\w][\w.-]{0,127}/`**: `\w` is a letter, a digit or `_`. So a tag starts with one of those, then has up to 127 more letters, digits, `_`, `.` or `-`: 128 characters at most, with no `/`.
- **`digest := digest-algorithm ":" digest-hex`**, at least 32 hex characters. In practice it's always `sha256:` and 64 hex characters.
- **`identifier := /[a-f0-9]{64}/`**: a full image ID with no `sha256:` prefix.

One rule isn't in the grammar but sits next to it (from the source, `reference.go`):

```go
	// RepositoryNameTotalLengthMax is the maximum total number of characters in a repository name.
	RepositoryNameTotalLengthMax = 255
```

```go
	if len(repo.path) > RepositoryNameTotalLengthMax {
		return nil, ErrNameTooLong
	}
```

`repo.path` is the path without the registry, so the 255-character limit counts `learn/app` but not `localhost:5000/`.

### Is the first part a registry?

`learn/app` and `localhost/app` both have two parts, but only one of them is a registry host. The rule is in `splitDockerDomain` (from the source, `normalize.go`):

```go
// splitDockerDomain splits a repository name to domain and remote-name.
// If no valid domain is found, the default domain is used. Repository name
// needs to be already validated before.
func splitDockerDomain(name string) (domain, remoteName string) {
	maybeDomain, maybeRemoteName, ok := strings.Cut(name, "/")
	if !ok {
		// Fast-path for single element ("familiar" names), such as "ubuntu"
		// or "ubuntu:latest". Familiar names must be handled separately, to
		// prevent them from being handled as "hostname:port".
		//
		// Canonicalize them as "docker.io/library/name[:tag]"

		// FIXME(thaJeztah): account for bare "localhost" or "example.com" names, which SHOULD be considered a domain.
		return defaultDomain, officialRepoPrefix + name
	}

	switch {
	case maybeDomain == localhost:
		// localhost is a reserved namespace and always considered a domain.
		domain, remoteName = maybeDomain, maybeRemoteName
	case maybeDomain == legacyDefaultDomain:
		// canonicalize the Docker Hub and legacy "Docker Index" domains.
		domain, remoteName = defaultDomain, maybeRemoteName
	case strings.ContainsAny(maybeDomain, ".:"):
		// Likely a domain or IP-address:
		//
		// - contains a "." (e.g., "example.com" or "127.0.0.1")
		// - contains a ":" (e.g., "example:5000", "::1", or "[::1]:5000")
		domain, remoteName = maybeDomain, maybeRemoteName
	case strings.ToLower(maybeDomain) != maybeDomain:
		// Uppercase namespaces are not allowed, so if the first element
		// is not lowercase, we assume it to be a domain-name.
		domain, remoteName = maybeDomain, maybeRemoteName
	default:
		// None of the above: it's not a domain, so use the default, and
		// use the name input the remote-name.
		domain, remoteName = defaultDomain, name
	}

	if domain == defaultDomain && !strings.ContainsRune(remoteName, '/') {
		// Canonicalize "familiar" names, but only on Docker Hub, not
		// on other domains:
		//
		// "docker.io/ubuntu[:tag]" => "docker.io/library/ubuntu[:tag]"
		remoteName = officialRepoPrefix + remoteName
	}

	return domain, remoteName
}
```

In order:

1. **No `/` at all** (`ubuntu`, `ubuntu:latest`): always Docker Hub, as `docker.io/library/ubuntu`. The `FIXME` admits that a bare `localhost` or `example.com` gets the same treatment.
2. **The first part is `localhost`**: a registry.
3. **The first part is `index.docker.io`**: rewritten to `docker.io`, Docker Hub's old name.
4. **The first part contains a `.` or a `:`**: a registry (`example.com`, `127.0.0.1`, `example:5000`, `[::1]:5000`).
5. **The first part has an uppercase letter**: a registry, because a namespace can't have one.
6. **Anything else**: a Docker Hub namespace.

Then a Docker Hub path with no `/` gets `library/` in front: `docker.io/alpine` becomes `docker.io/library/alpine`. The defaults it uses (from the source, `normalize.go`):

```go
	legacyDefaultDomain = "index.docker.io"
```

```go
	defaultDomain = "docker.io"
```

```go
	officialRepoPrefix = "library/"

	// defaultTag is the default tag if no tag is provided.
	defaultTag = "latest"
```

## Every rule, tested

`docker tag SOURCE TARGET` parses `TARGET` with that package, so it is the quickest way to try a name. It needs no registry and no network: the name only lives on this machine.

```console runnable
$ docker tag busybox learn/app:1 && docker tag busybox localhost:5000/learn/app:1 && docker tag busybox registry.example.com:8443/team/sub/app:v2 && docker tag busybox learn/app && docker image ls --format '{{.Repository}} {{.Tag}} {{.ID}}' | grep -E 'busybox|app' | sort
busybox latest fd7dc98638c8
learn/app 1 fd7dc98638c8
learn/app latest fd7dc98638c8
localhost:5000/learn/app 1 fd7dc98638c8
registry.example.com:8443/team/sub/app v2 fd7dc98638c8
```

Four names, and the same `IMAGE ID` on every line: `docker tag` copies nothing. It adds a name to an image that already exists.

- `learn/app 1`: Docker Hub, namespace `learn`, repository `app`, tag `1`.
- `learn/app latest`: `docker tag busybox learn/app` had no tag, so it got `latest` (`defaultTag`).
- `localhost:5000/learn/app 1`: a registry at `localhost:5000`. `REPOSITORY` shows the registry too, because it's part of the name.
- `registry.example.com:8443/team/sub/app v2`: a registry with a port, and a path of three components. The grammar allows any number of `/`-separated components; how many a given registry accepts is that registry's choice.

### Short names and full names

```console runnable
$ docker image inspect -f '{{.Id}}' learn/app:1 docker.io/learn/app:1 index.docker.io/learn/app:1 busybox library/busybox docker.io/library/busybox:latest | sort | uniq -c
      6 sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
```

Six spellings, one image ID six times: `uniq -c` counted 6 identical lines. `learn/app:1`, `docker.io/learn/app:1` and `index.docker.io/learn/app:1` are one name; so are `busybox`, `library/busybox` and `docker.io/library/busybox:latest`. Docker stores the full form and prints the short "familiar" form:

```console runnable
$ docker image inspect -f '{{json .RepoTags}}' busybox | tr ',' '\n'
["learn/app:1"
"learn/app:latest"
"busybox:latest"
"localhost:5000/learn/app:1"
"registry.example.com:8443/team/sub/app:v2"]
```

`RepoTags` is every name pointing at this image. They are all in short form: `docker.io/` is dropped, and `library/` too. `localhost:5000/...` and `registry.example.com:8443/...` stay as they are, because they aren't on Docker Hub.

### What's valid

```console runnable
$ for r in learn/App:1 Learn/app:1 learn/app:-1 learn/app:.1 learn/app:a/b learn//app learn/app_ learn/a_b learn/a__b learn/a___b learn/a---b learn/a.-b learn/a.b LEARN:5000/app localhost/app '[::1]:5000/app'; do printf '%-16s ' "$r"; docker tag busybox "$r" 2>&1 && echo ok; done
learn/App:1      error parsing reference: "learn/App:1" is not a valid repository/tag: invalid reference format: repository name (learn/App) must be lowercase
Learn/app:1      ok
learn/app:-1     error parsing reference: "learn/app:-1" is not a valid repository/tag: invalid reference format
learn/app:.1     error parsing reference: "learn/app:.1" is not a valid repository/tag: invalid reference format
learn/app:a/b    error parsing reference: "learn/app:a/b" is not a valid repository/tag: invalid reference format
learn//app       error parsing reference: "learn//app" is not a valid repository/tag: invalid reference format
learn/app_       error parsing reference: "learn/app_" is not a valid repository/tag: invalid reference format
learn/a_b        ok
learn/a__b       ok
learn/a___b      error parsing reference: "learn/a___b" is not a valid repository/tag: invalid reference format
learn/a---b      ok
learn/a.-b       error parsing reference: "learn/a.-b" is not a valid repository/tag: invalid reference format
learn/a.b        ok
LEARN:5000/app   ok
localhost/app    ok
[::1]:5000/app   ok
```

Line by line:

- **`learn/App:1`**: refused. "repository name (learn/App) must be lowercase". `Parse` tries the reference again in lowercase, and when that one is valid, it reports the case instead of a vague `invalid reference format` (from the source, `reference.go`, lines 237–239: `ErrNameContainsUppercase`).
- **`Learn/app:1`**: accepted! `Learn` has an uppercase letter, so rule 5 makes it a *registry host* named `Learn`, and `app` is the path. Pushing it would try to reach a server called `Learn`.
- **`learn/app:-1`, `learn/app:.1`**: refused. A tag must start with a letter, a digit or `_`.
- **`learn/app:a/b`**: refused. A tag can't contain `/`.
- **`learn//app`**: refused. An empty path component.
- **`learn/app_`**: refused. A component must end with a letter or a digit.
- **`learn/a_b`, `learn/a__b`**: accepted. One `_` and exactly two `__` are separators.
- **`learn/a___b`**: refused. Three underscores aren't a separator.
- **`learn/a---b`**: accepted. `[-]*` allows any number of dashes.
- **`learn/a.-b`**: refused. `.` and `-` can't be mixed into one separator.
- **`learn/a.b`**: accepted. `a.b` is one component with a `.` separator.
- **`LEARN:5000/app`**: accepted. The registry host is a domain name, and `domain-component` allows `[a-zA-Z0-9]`: uppercase is fine in a host, never in a path.
- **`localhost/app`**: accepted, as a registry called `localhost` on the default port.
- **`[::1]:5000/app`**: accepted. An IPv6 host must be in brackets.

### Limits

```console runnable
$ T=$(printf 'v%.0s' $(seq 128)); docker tag busybox learn/app:$T && echo "${#T} characters: ok"; docker tag busybox learn/app:${T}v 2>&1 | sed 's/v\{129\}/<129 v>/'
128 characters: ok
error parsing reference: "learn/app:<129 v>" is not a valid repository/tag: invalid reference format
```

A tag of 128 characters is fine; 129 is `invalid reference format` (`sed` replaced the 129 `v`s with `<129 v>` to keep the line short).

```console runnable
$ N=$(printf 'a%.0s' $(seq 249)); docker tag busybox learn/$N:1 && echo "learn/ + ${#N} characters: ok"; docker tag busybox learn/${N}a:1 2>&1 | sed 's/a\{250\}/<250 a>/'
learn/ + 249 characters: ok
error parsing reference: "learn/<250 a>:1" is not a valid repository/tag: repository name must not be more than 255 characters
```

`learn/` (6 characters) plus 249 `a`s makes a path of exactly 255: fine. One more and the error is specific: "repository name must not be more than 255 characters" (`ErrNameTooLong`).

```console runnable
$ docker image ls --format '{{.Repository}}' | grep -c -E '^(learn|localhost|registry|Learn|LEARN|\[)'; docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(learn|localhost|registry\.example|Learn|LEARN|\[)' | xargs docker rmi | grep -c Untagged
14
14
```

Cleanup: fourteen test names, and `docker rmi` untagged all fourteen. Busybox itself still has `busybox:latest`, so only the names went.

```quiz
id: registry-part
question: Which reference does Docker send to a registry other than Docker Hub?
options:
  - "`grafana/grafana:12.1`"
  - "`library/alpine`"
  - text: "`ghcr.io/dockersamples/example-voting-app-vote:pr-311`"
    correct: true
  - text: "`myorg/team/app:1.0`"
    why: "`myorg` has no `.`, no `:`, isn't `localhost` and is lowercase, so `splitDockerDomain` keeps Docker Hub and treats `myorg/team/app` as the path."
explain: "`ghcr.io` contains a `.`, so rule 4 of `splitDockerDomain` makes it the registry host."
```

```quiz
id: uppercase-first
question: "`docker tag busybox Learn/app:1` succeeds. Why?"
options:
  - Docker lowercases names before storing them
  - Uppercase letters are allowed in tags and namespaces
  - text: "`Learn` has an uppercase letter, so it is read as a registry host, and hosts may contain uppercase letters"
    correct: true
  - It doesn't really succeed; the name is dropped
explain: "Rule 5 of `splitDockerDomain`: a namespace can't contain uppercase letters, so an uppercase first part must be a host. A push would try to connect to a server named `Learn`."
```

```quiz
id: separators
question: Which repository name is valid?
options:
  - "`learn/app_`"
  - "`learn/a___b`"
  - "`learn/a.-b`"
  - text: "`learn/a---b`"
    correct: true
explain: "The separator is `[_.]|__|[-]*`: one `_` or `.`, exactly two `__`, or any number of `-`. A component also has to end with a letter or a digit, which rules out `app_`."
```

## Tags are pointers

```console runnable
$ docker tag alpine:3.22 learn/base:1 && docker tag alpine:3.22 learn/base:1.0 && docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -E '^(alpine:3.22|learn/base)' | sort
alpine:3.22 5291449c3df7
learn/base:1 5291449c3df7
learn/base:1.0 5291449c3df7
```

Three names, one image ID, `5291449c3df7`. The tag `learn/base:1` holds no data of its own.

```console runnable
$ docker image inspect -f '{{json .RepoTags}}' alpine:3.22
["learn/base:1","learn/base:1.0","alpine:3.22"]
```

The image's `RepoTags` now lists all three.

### Moving a tag

```console runnable
$ docker tag busybox learn/base:1 && docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -E '^(alpine:3.22|busybox|learn/base)' | sort
alpine:3.22 5291449c3df7
busybox:latest fd7dc98638c8
learn/base:1 fd7dc98638c8
learn/base:1.0 5291449c3df7
```

`docker tag busybox learn/base:1` didn't fail because `learn/base:1` already existed: it moved the name to busybox (`fd7dc98638c8`). `learn/base:1.0` and `alpine:3.22` still point at alpine. A registry works the same way: whoever can push to `nginx` can point `nginx:alpine` at a new build at any time, and that's how tags such as `3.22` follow patch releases (`3.22` is `3.22.6` below).

```console runnable
$ docker rmi learn/base:1.0 learn/base:1; docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E '^(alpine:3.22|busybox)'
Untagged: learn/base:1.0
Untagged: learn/base:1
alpine:3.22
busybox:latest
```

`docker rmi` with a tag that isn't an image's last name only removes the name: `Untagged:`, and nothing deleted. Both images are still here under their own names.

## Digests name content

"The _digest_ property of a Descriptor acts as a content identifier, enabling content addressability. It uniquely identifies content by taking a collision-resistant hash of the bytes. If the _digest_ can be communicated in a secure manner, one can verify content from an insecure source by recalculating the digest independently, ensuring the content has not been modified" (from the OCI image spec, *descriptor.md*). Change one byte and the digest changes. Pulling prints it:

```console runnable
$ docker pull alpine:3.22
3.22: Pulling from library/alpine
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
docker.io/library/alpine:3.22
```

- **`Digest:`**: the SHA-256 of what the tag points to right now. `alpine:3.22` is a multi-platform image, so that is the digest of an **image index**, a list of one manifest per platform.
- **`Status: Image is up to date`**: the local copy already has that digest, so nothing was downloaded.
- **The last line**: the full reference that was pulled, with `docker.io/library/` filled in.

```console runnable
$ docker images --digests alpine
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED       SIZE
alpine       3.22      sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8   5291449c3df7   2 weeks ago   13.4MB
```

`--digests` adds the `DIGEST` column (from the docs: "As long as the input used to generate the image is unchanged, the digest value is predictable"). With the containerd image store the `IMAGE ID` is the first 12 characters of that same digest.

```console runnable
$ docker image inspect -f '{{.Id}}{{println}}{{json .RepoDigests}}{{println}}{{json .Descriptor}}' alpine:3.22
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
["alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"]
{"digest":"sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8","mediaType":"application/vnd.oci.image.index.v1+json","size":9218}
```

Three views of one fact:

- **`Id`**: `sha256:5291449c…`, the index digest.
- **`RepoDigests`**: one `name@digest` for each repository this content came from. Only `alpine` here; a name you tag locally has no registry digest until you push it.
- **`Descriptor`**: an OCI descriptor of what the ID names. `mediaType` says it's an image index, `digest` is its hash, and `size` is its length in bytes, 9218. A descriptor is the same three fields everywhere in OCI: whoever holds a descriptor can fetch exactly those bytes and check them.

### One index, many platforms

```console runnable
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       13.4MB         4.21MB
├─ linux/amd64          3e9b4b680bfc           0B             0B
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

`--tree` is marked "(EXPERIMENTAL)" in the docs, and lists the index's manifests. The index holds eight platforms, each with its own ID. Only `linux/arm64/v8`, this machine's platform, has content on disk: `DISK USAGE` 13.3MB (unpacked) and `CONTENT SIZE` 4.12MB (compressed layers). The others are just entries in the index, with `0B`. The top line is the sum.

```console runnable
$ docker image inspect --platform linux/arm64 -f '{{json .Descriptor}}' alpine:3.22
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f","size":1025,"annotations":{"com.docker.official-images.bashbrew.arch":"arm64v8","org.opencontainers.image.base.name":"scratch","org.opencontainers.image.created":"2026-09-17T20:37:26Z","org.opencontainers.image.revision":"32cb3f1f45f4fee15882936c06a264eb9e5130fe","org.opencontainers.image.source":"https://github.com/alpinelinux/docker-alpine.git#32cb3f1f45f4fee15882936c06a264eb9e5130fe:aarch64","org.opencontainers.image.url":"https://hub.docker.com/_/alpine","org.opencontainers.image.version":"3.22.6"},"platform":{"architecture":"arm64","os":"linux","variant":"v8"}}
```

`--platform` picks one manifest out of the index: an image **manifest** (`mediaType ...manifest.v1+json`), 1025 bytes, digest `sha256:2e1a7aa4cbc4…`, the same as the `linux/arm64/v8` line above. Its `annotations` record who built it and from where: Docker Official Images' `bashbrew` architecture name, the base (`scratch`), the build time, the git revision and source, and the version `3.22.6`.

So one multi-platform image has two kinds of digest: one for the index, valid on every platform, and one per platform manifest.

## Pulling and running by digest

```console runnable
$ D=$(docker images --digests --format '{{.Digest}}' alpine:3.22); echo $D; docker rmi alpine:3.22 >/dev/null; docker pull alpine@$D
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8: Pulling from library/alpine
16fc4f52163f: Pulling fs layer
16fc4f52163f: Download complete
37a98a5c0ed3: Download complete
237cf59f8e65: Download complete
16fc4f52163f: Pull complete
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Downloaded newer image for alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

`D` is the index digest, read from the local image. After `docker rmi`, pulling `alpine@$D` downloads the same content again (`Pulling fs layer`, `Download complete`, `Pull complete`) and verifies it: the `Digest:` printed is the one asked for. "When pulling an image by digest, you specify exactly which version of an image to pull. Doing so, allows you to 'pin' an image to that version" (from the docs, *docker image pull*).

```console runnable
$ docker image ls --digests alpine
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED       SIZE
alpine       <none>    sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8   5291449c3df7   2 weeks ago   13.4MB
```

Pulled by digest only, the image has no tag: `TAG <none>`, with the digest and the same ID.

```console runnable
$ docker run --rm alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 cat /etc/alpine-release
3.22.6
```

`run` takes a digest too, and the content is the `3.22.6` release.

### A tag and a digest together

```console runnable
$ docker pull alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8; docker image ls --digests alpine
docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8: Pulling from library/alpine
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
docker.io/library/alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED       SIZE
alpine       <none>    sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8   5291449c3df7   2 weeks ago   13.4MB
```

`alpine:3.21@sha256:5291…` names tag `3.21` and the digest of `3.22`. Docker resolved the digest and ignored the tag: `Status: Image is up to date`, nothing downloaded, and still no `3.21` tag in the list. **The digest wins.** The tag in such a reference is a comment for humans.

```console runnable
$ docker run -d --name by-dig alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 sleep 1d >/dev/null; docker inspect -f '{{.Config.Image}} {{.Image}}' by-dig; docker rm -f by-dig >/dev/null
alpine:3.21@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

A container keeps the reference exactly as typed in `Config.Image` (tag, digest and all), and the ID it actually used in `.Image`: the `3.22` index. If the tag says `3.21`, it's lying, and nothing checks it. Keep the tag honest when you write `tag@digest`.

### Wrong digests

```console runnable
$ docker pull alpine@sha256:5291449c; docker pull alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa9
invalid reference format
Error response from daemon: failed to resolve reference "docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa9": docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa9: not found
```

- **A short digest** fails in the CLI's parser: `invalid reference format`. A digest is the whole hash; there's no prefix matching as with image IDs.
- **One character off** (the last `8` changed to `9`) is a perfectly valid digest that doesn't exist: the registry answers `not found`.

```console runnable
$ docker pull busybox@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Error response from daemon: failed to resolve reference "docker.io/library/busybox@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8": docker.io/library/busybox@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8: not found
```

A digest belongs to a repository. Busybox's repository has no manifest with alpine's digest, so the same hash under `busybox` is `not found`.

### A platform's digest

```console runnable
$ P=$(docker image inspect --platform linux/arm64 -f '{{.Descriptor.Digest}}' alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8); echo $P; docker run --rm alpine@$P cat /etc/alpine-release
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Unable to find image 'alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f' locally
docker.io/library/alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f: Pulling from library/alpine
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Status: Downloaded newer image for alpine@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
3.22.6
```

The arm64 manifest digest from the index can be run directly. It isn't an index, so it names one platform's content, whatever machine runs it:

```console runnable
$ P=$(docker image inspect --platform linux/amd64 -f '{{.Descriptor.Digest}}' alpine:3.22); echo $P; docker run --rm alpine@$P uname -m; uname -m
sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
Unable to find image 'alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764' locally
docker.io/library/alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764: Pulling from library/alpine
Digest: sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
Status: Downloaded newer image for alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
x86_64
aarch64
```

On this arm64 machine (the last line, `aarch64`), the `linux/amd64` manifest digest pulled and ran amd64 content: `uname -m` in the container says `x86_64`, under emulation. No `--platform` was given, so Docker printed a `WARNING` that the image's platform doesn't match the host's, and ran it anyway: the digest decided. Pin the **index digest** to get each machine's own platform; pin a **manifest digest** only when you mean one platform.

```quiz
id: digest-change
question: A publisher rebuilds `app:2.0` with a security fix and pushes it under the same tag. What happens to references by digest to the old build?
options:
  - They now resolve to the new build
  - text: They still resolve to the old build, as long as the registry keeps it
    correct: true
  - They fail until you update the digest
  - They resolve to whichever build is smaller
explain: A digest is computed from the content, so it can't follow a tag to new content. Pinning gives repeatability, and you update the digest on purpose to take a fix.
```

```quiz
id: tag-plus-digest
question: "`docker pull alpine:3.21@sha256:5291…` names a `3.21` tag and the digest of `3.22.6`. What is pulled?"
options:
  - "`3.21`, because the tag comes first"
  - text: "`3.22.6`, the content with that digest; the tag is ignored"
    correct: true
  - Both images
  - Nothing, because the tag and the digest disagree
explain: When a reference has both, the digest decides. Docker doesn't check that the tag still points at that digest, so a wrong tag goes unnoticed.
```

```quiz
id: index-vs-manifest
question: "You pin `FROM alpine@sha256:2e1a7aa4…`, the `linux/arm64/v8` manifest digest. What does an amd64 build machine get?"
options:
  - The amd64 image, because Docker picks the right platform
  - text: The arm64 image, because a manifest digest names one platform's content
    correct: true
  - An error, because the digest isn't an index
  - Nothing, the digest is only a hint
explain: Only an index digest lists several platforms. A manifest digest names exactly one image for one platform, which then runs under emulation, or not at all.
```

## Which to use

| Situation | Use |
| --- | --- |
| Trying things out, local development | A tag, preferably a specific one such as `nginx:1.29-alpine` |
| CI and production | The index digest, often written `name:tag@sha256:…` so it stays readable |
| Your own releases | An immutable tag per build (a version or a git SHA), plus moving tags such as `1` and `latest` |

"Using this feature 'pins' an image to a specific version in time. Docker does therefore not pull updated versions of an image, which may include security updates. If you want to pull an updated image, you need to change the digest accordingly" (from the docs, *docker image pull*). *Image provenance and scanning basics* in [[security]] shows what an old pin costs, and [[supply-chain-security]] shows bots that update pins for you.

```command
id: digests-flag
question: List your local `alpine` images together with their digests.
accept:
  - docker images --digests alpine
  - docker image ls --digests alpine
  - docker images alpine --digests
  - docker image ls alpine --digests
pattern: '^docker (images|image ls) (--digests alpine|alpine --digests)$'
```

```command
id: tree-cmd
question: Show the platforms of the multi-platform image `alpine:3.22` as a tree.
accept:
  - docker image ls --tree alpine:3.22
  - docker images --tree alpine:3.22
  - docker image ls alpine:3.22 --tree
pattern: '^docker (images|image ls) (--tree alpine:3\.22|alpine:3\.22 --tree)$'
```

```mistakes
- **Assuming `latest` is the newest.** It's only the default tag (`defaultTag = "latest"`). The publisher decides what it points to.
- **Expecting a tag to pin a version.** Tags move: `alpine:3.22` has been every 3.22 patch release in turn. Pin a digest.
- **Uppercase in a repository name.** `learn/App` is refused. `Learn/app` is accepted, but as a registry host called `Learn`.
- **Reading `learn/app` as a local image.** With no registry host it means `docker.io/learn/app`, so a push goes to Docker Hub. A local registry needs `localhost:5000/learn/app`.
- **Trusting the tag in `tag@digest`.** Docker ignores it and never checks it.
- **Pinning a platform manifest by accident.** Copy the digest from `docker images --digests` or `Digest:` after a pull (the index), not from one line of `--tree`.
```

## Practice

```task
id: fqn
title: Expand a short name
goal: Write the fully qualified reference that the short name `nginx` expands to into `~/lab/m03/fqn.txt`, including registry, namespace, repository and tag.
hints:
  - "Four parts, three defaults: `defaultDomain`, `officialRepoPrefix` and `defaultTag`."
checks:
  - name: fqn.txt holds the full reference
    run: cat /home/learner/lab/m03/fqn.txt
    expect: docker.io/library/nginx:latest
solution: |
  mkdir -p /home/learner/lab/m03
  echo docker.io/library/nginx:latest > /home/learner/lab/m03/fqn.txt
```

```task
id: by-digest
title: Run an image by its digest
goal: Find the digest reference of `alpine:3.22` (pull it first if needed), then run a container named `by-digest` from that digest reference, printing `pinned`. Keep the container.
hints:
  - "`docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22` prints `alpine@sha256:…`."
checks:
  - name: by-digest was created from a digest reference
    run: docker inspect -f '{{.Config.Image}}' by-digest
    match: 'alpine@sha256:[a-f0-9]{64}'
  - name: It is the digest of alpine:3.22, and it printed pinned
    run: echo "$(docker inspect -f '{{.Config.Image}}' by-digest | grep -c "$(docker images --digests --format '{{.Digest}}' alpine:3.22)") $(docker logs by-digest)"
    expect: 1 pinned
solution: |
  docker pull -q alpine:3.22
  d=$(docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22)
  docker run --name by-digest "$d" echo pinned
```

```task
id: tag-at-digest
title: Pin with a readable tag
goal: "Run a container named `pinned-tag` from `alpine:3.22` written as `alpine:3.22@sha256:…` (the tag, then the index digest), printing `ok`. Keep the container."
hints:
  - "Get the digest with `docker images --digests --format '{{.Digest}}' alpine:3.22`."
checks:
  - name: pinned-tag was created from a tag@digest reference
    run: docker inspect -f '{{.Config.Image}}' pinned-tag
    match: 'alpine:3\.22@sha256:[a-f0-9]{64}'
  - name: It used the alpine:3.22 image, and printed ok
    run: echo "$(docker inspect -f '{{.Image}}' pinned-tag | grep -c "$(docker image inspect -f '{{.Id}}' alpine:3.22)") $(docker logs pinned-tag)"
    expect: 1 ok
solution: |
  docker pull -q alpine:3.22
  d=$(docker images --digests --format '{{.Digest}}' alpine:3.22)
  docker run --name pinned-tag "alpine:3.22@$d" echo ok
```

```task
id: two-tags
title: One image, three names
goal: Give `alpine:3.22` two more names, `learn/base:1` and `learn/base:1.0`, and confirm that all three share one image ID.
checks:
  - name: learn/base:1 and learn/base:1.0 exist
    run: docker image inspect -f ok learn/base:1 learn/base:1.0 | wc -l
    expect: "2"
  - name: All three names point to the same image
    run: docker image inspect -f '{{.Id}}' alpine:3.22 learn/base:1 learn/base:1.0 | sort -u | wc -l
    expect: "1"
solution: |
  docker tag alpine:3.22 learn/base:1
  docker tag alpine:3.22 learn/base:1.0
  docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'
```
