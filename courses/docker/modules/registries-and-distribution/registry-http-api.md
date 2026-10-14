---
id: registry-http-api
title: The registry HTTP API
summary: "Every registry speaks the OCI Distribution API, and every docker pull and push is a sequence of its requests. Call it with curl against registry:3: read each error code (a plain-text 404 included, and DIGEST_INVALID on a GET), page catalogs and tags with Link within the 100 and 1000 limits, negotiate manifest types (registry:3 sends an OCI index whatever Accept says), check digests, fetch ranges of blobs, and upload blobs in one PUT, in chunks with a 416 to recover from, by mount, and by the single POST registry:3 ignores. Then push a manifest, watch ?tag= ignored and a 4 MiB limit answered with 400, and point Location headers with http.host and relativeurls."
minutes: 40
objectives:
  - Call the endpoints of the OCI Distribution API with curl, and read their status codes, headers and error codes
  - Page through repositories and tags with n, last and the Link header, within the registry's limits
  - Fetch manifests with the right Accept headers, resolve a tag to a digest with HEAD, and check digests and blobs
  - Upload blobs in one request, in chunks and by mount, and push a manifest that names them
  - Control the URLs the registry returns with http.host and relativeurls
sources:
  - title: OCI Distribution specification
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md
  - title: "Distribution: HTTP API V2"
    url: https://distribution.github.io/distribution/spec/api/
  - title: "Distribution configuration: catalog, tags and http"
    url: https://distribution.github.io/distribution/about/configuration/#catalog
resources:
  - title: OCI image manifest specification
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
    kind: reference
    note: "The fields of a manifest, and the media types of configs and layers."
  - title: "OCI distribution: content negotiation"
    url: https://github.com/opencontainers/distribution-spec/blob/main/content-negotiation.md
    kind: reference
    note: "How clients and registries agree on a manifest type with Accept and Content-Type."
  - title: crane
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: tool
    note: "A command line client for the same API: ls, digest, manifest, blob, copy."
  - title: regclient
    url: https://github.com/regclient/regclient
    kind: tool
    note: "regctl, another registry client, handy for scripts."
---
## One API for every registry

`docker pull`, `docker push`, crane, oras, skopeo and BuildKit all talk to registries through one small HTTP API. Its definition is the **OCI Distribution specification**, and it comes from Docker: "The spec is based on the specification for the Docker Registry HTTP API V2 protocol" (from the spec). Docker Hub, GitHub's and Amazon's registries, Harbor and the `registry:3` you run all speak it. Learn it once and you can script any of them with `curl`, check what a tool did, and read the errors tools print.

The spec sorts the API into four groups, and a registry must implement at least the first:

> 1. **Pull** - Clients are able to pull from the registry
> 2. **Push** - Clients are able to push to the registry
> 3. **Content Discovery** - Clients are able to list or otherwise query the content stored in the registry
> 4. **Content Management** - Clients are able to control the full life-cycle of the content stored in the registry

Every request in this lesson runs on node1, against a `registry:3` published on port 5000, so plain HTTP on `localhost` works without TLS. The registry holds:

- **`tools/alpine`**: `alpine:3.22`, pushed under five tags, `1`, `2`, `3`, `3.22` and `latest`.
- **`lab/a`** to **`lab/e`**: `busybox`, one tag `1` each.
- **`team/multi`**: an image built with BuildKit, tag `1`.

These are all the requests a client can make. The table is the spec's own (from the spec, *Endpoints*), with the codes it allows for success and failure:

| ID | Method | Path | Success | Failure |
| --- | --- | --- | --- | --- |
| end-1 | `GET` | `/v2/` | `200` | `404`/`401` |
| end-2 | `GET` / `HEAD` | `/v2/<name>/blobs/<digest>` | `200` | `404` |
| end-3 | `GET` / `HEAD` | `/v2/<name>/manifests/<tag-or-digest>` | `200` | `404` |
| end-4a | `POST` | `/v2/<name>/blobs/uploads/` | `202` | `404` |
| end-4b | `POST` | `/v2/<name>/blobs/uploads/?digest=<digest>` | `201`/`202` | `404`/`400` |
| end-4c | `POST` | `/v2/<name>/blobs/uploads/?digest-algorithm=<algorithm>` | `201`/`202` | `404`/`400` |
| end-5 | `PATCH` | `<blob-push-location>` | `202` | `404`/`416` |
| end-6 | `PUT` | `<blob-push-location>?digest=<digest>` | `201` | `404`/`400`/`416` |
| end-7a | `PUT` | `/v2/<name>/manifests/<tag-or-digest>` | `201` | `404`/`413` |
| end-7b | `PUT` | `/v2/<name>/manifests/<digest>?tag=1&tag=2&tag=3` | `201` | `404`/`413` |
| end-8a | `GET` | `/v2/<name>/tags/list` | `200` | `404` |
| end-8b | `GET` | `/v2/<name>/tags/list?n=<integer>&last=<tagname>` | `200` | `404` |
| end-9 | `DELETE` | `/v2/<name>/manifests/<tag-or-digest>` | `202` | `404`/`400`/`405` |
| end-10 | `DELETE` | `/v2/<name>/blobs/<digest>` | `202` | `404`/`400`/`405` |
| end-11 | `POST` | `/v2/<name>/blobs/uploads/?mount=<digest>&from=<other_name>` | `201`/`202` | `404` |
| end-12a | `GET` | `/v2/<name>/referrers/<digest>` | `200` | `404`/`400` |
| end-12b | `GET` | `/v2/<name>/referrers/<digest>?artifactType=<artifactType>` | `200` | `404`/`400` |
| end-13 | `GET` | `<blob-push-location>` | `204` | `404` |
| end-14 | `DELETE` | `<blob-push-location>` | `204` | `404`/`400` |

- **`<name>`** is the repository, such as `tools/alpine`, and may have several parts separated by `/`.
- **`<blob-push-location>`** is the URL the registry hands out when an upload starts. *Uploading a blob* below uses it.
- The `/v2/_catalog` this lesson also uses is **not** in the table. It is a Distribution extension that most registries share, and many hosted registries refuse it.
- The two `DELETE` rows (end-9, end-10) are the next lesson, *Deleting images and reclaiming space*. The referrers rows (end-12) are *OCI artifacts and referrers*.

The first request a client makes is `GET /v2/`. It tells the client that the API is there, and whether it must log in:

```console runnable
$ curl -si localhost:5000/v2/; echo
HTTP/1.1 200 OK
Content-Length: 2
Content-Type: application/json
Docker-Distribution-Api-Version: registry/2.0
Date: Mon, 05 Oct 2026 04:21:06 GMT

{}
```

- **`200 OK`** and the body **`{}`**: the API is there, and this registry wants no login. A registry with authentication answers `401` with a `WWW-Authenticate` header naming the login method, as *TLS and authentication* showed.
- **`Content-Length: 2`** is the two bytes `{}`. The body has no newline, so `; echo` adds one for the terminal.
- **`Docker-Distribution-Api-Version: registry/2.0`** is a header from the Docker days. "Unless documented elsewhere in the spec, these headers are OPTIONAL and clients SHOULD NOT depend on them" (from the spec).

## Errors

Every failure the registry understands comes back as JSON in the same shape: an object with an `errors` array, each error with a `code`, a `message` and an optional `detail`. These requests each ask for something that is not there; `-w ' %{http_code}\n'` prints the status after the body:

```console runnable
$ for u in /v2/nope/x/tags/list /v2/Lab/a/tags/list /v2/tools/alpine/manifests/9 /v2/tools/alpine/manifests/-bad /v2/tools/alpine/blobs/sha256:0000000000000000000000000000000000000000000000000000000000000000 /v2/tools/alpine/blobs/sha256:123; do curl -s -w ' %{http_code}\n' localhost:5000$u; done
{"errors":[{"code":"NAME_UNKNOWN","message":"repository name not known to registry","detail":{"name":"nope/x"}}]}
 404
{"errors":[{"code":"NAME_UNKNOWN","message":"repository name not known to registry","detail":{"name":"Lab/a"}}]}
 404
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown","detail":"unknown tag=9"}]}
 404
404 page not found
 404
{"errors":[{"code":"BLOB_UNKNOWN","message":"blob unknown to registry","detail":"sha256:0000000000000000000000000000000000000000000000000000000000000000"}]}
 404
{"errors":[{"code":"DIGEST_INVALID","message":"provided digest did not match uploaded content","detail":"invalid checksum digest length"}]}
 400
```

- **`/v2/nope/x/tags/list`**: no repository `nope/x`. **`NAME_UNKNOWN`**, `404`, and the `detail` is an object with the name.
- **`/v2/Lab/a/tags/list`**: a name with a capital letter. The spec allows only lowercase names, matching `[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*(\/[a-z0-9]+((\.|_|__|-+)[a-z0-9]+)*)*`, and it has a code for this, `NAME_INVALID`. `registry:3` answers **`NAME_UNKNOWN`** instead, the same as for a name that is valid but missing.
- **`/v2/tools/alpine/manifests/9`**: no tag `9`. **`MANIFEST_UNKNOWN`**, with the detail `unknown tag=9`.
- **`/v2/tools/alpine/manifests/-bad`**: a tag must match `[a-zA-Z0-9_][a-zA-Z0-9._-]{0,127}` (from the spec), so it cannot start with `-`. No route of the registry matches the path, and the answer is Go's plain-text **`404 page not found`**, not JSON. A client that parses every error body as JSON fails here.
- **`/v2/tools/alpine/blobs/sha256:000…`**: a valid digest that no blob has. **`BLOB_UNKNOWN`**, with the digest as the detail.
- **`/v2/tools/alpine/blobs/sha256:123`**: a digest of the wrong length. **`400`** and **`DIGEST_INVALID`**. The message, `provided digest did not match uploaded content`, is the fixed text of that code and makes no sense for a GET. The `detail`, `invalid checksum digest length`, says what went wrong. Read the detail, not the message.

The spec lists the codes a client can meet (from the spec, *Error Codes*):

| ID | Code | Message |
| --- | --- | --- |
| code-1 | `BLOB_UNKNOWN` | blob unknown to registry |
| code-2 | `BLOB_UPLOAD_INVALID` | blob upload invalid |
| code-3 | `BLOB_UPLOAD_UNKNOWN` | blob upload unknown to registry |
| code-4 | `DIGEST_INVALID` | provided digest did not match uploaded content |
| code-5 | `MANIFEST_BLOB_UNKNOWN` | manifest references a manifest or blob unknown to registry |
| code-6 | `MANIFEST_INVALID` | manifest invalid |
| code-7 | `MANIFEST_UNKNOWN` | manifest unknown to registry |
| code-8 | `NAME_INVALID` | invalid repository name |
| code-9 | `NAME_UNKNOWN` | repository name not known to registry |
| code-10 | `SIZE_INVALID` | provided length did not match content length |
| code-11 | `UNAUTHORIZED` | authentication required |
| code-12 | `DENIED` | requested access to the resource is denied |
| code-13 | `UNSUPPORTED` | the operation is unsupported |
| code-14 | `TOOMANYREQUESTS` | too many requests |

`UNAUTHORIZED` is what a missing or wrong login gives, with `401`. `DENIED` is a login that worked but lacks the right, such as a push to a repository you may only pull. `TOOMANYREQUESTS` is the `429` of Docker Hub's pull limit, in *Docker Hub in depth*. `registry:3` also sends codes outside the list, such as `PAGINATION_NUMBER_INVALID` and `RANGE_INVALID` below. The spec allows that: "The client MAY encounter error codes targeting Docker schema1 manifests, such as `TAG_INVALID`, or `MANIFEST_UNVERIFIED`. These error codes are OPTIONAL and clients SHOULD NOT depend on them" (from the spec).

## Lists, a page at a time

`/v2/_catalog` lists the repositories, in order:

```console runnable
$ curl -s localhost:5000/v2/_catalog
{"repositories":["lab/a","lab/b","lab/c","lab/d","lab/e","team/multi","tools/alpine"]}
```

A registry with thousands of repositories does not send them all at once. **`n`** sets the page size, and when there is more, a **`Link`** header gives the URL of the next page:

```console runnable
$ curl -si 'localhost:5000/v2/_catalog?n=2'
HTTP/1.1 200 OK
Content-Type: application/json
Docker-Distribution-Api-Version: registry/2.0
Link: </v2/_catalog?last=lab%2Fb&n=2>; rel="next"
Date: Mon, 05 Oct 2026 04:18:31 GMT
Content-Length: 35

{"repositories":["lab/a","lab/b"]}
```

- **`Link: </v2/_catalog?last=lab%2Fb&n=2>; rel="next"`** is in the format of RFC 8288: the URL in angle brackets, then `rel="next"`. The URL is a path; add the registry's address in front of it.
- **`last=lab%2Fb`** is the last name of this page, `lab/b`, with the `/` URL-encoded. The next page starts after it.

A script follows `Link` until a response has none:

```console runnable
$ url='/v2/_catalog?n=2'; while [ -n "$url" ]; do r=$(curl -si "localhost:5000$url" | tr -d '\r'); echo "$url -> $(echo "$r" | tail -1)"; url=$(echo "$r" | sed -n 's/^Link: <\(.*\)>; rel="next"/\1/p'); done
/v2/_catalog?n=2 -> {"repositories":["lab/a","lab/b"]}
/v2/_catalog?last=lab%2Fb&n=2 -> {"repositories":["lab/c","lab/d"]}
/v2/_catalog?last=lab%2Fd&n=2 -> {"repositories":["lab/e","team/multi"]}
/v2/_catalog?last=team%2Fmulti&n=2 -> {"repositories":["tools/alpine"]}
```

- **`curl -si`** prints the headers with the body. **`tr -d '\r'`** removes the carriage returns that end each HTTP header line, so `sed` can match them.
- **`tail -1`** is the body, the last line. **`sed -n 's/^Link: <\(.*\)>; rel="next"/\1/p'`** prints the URL inside the brackets, or nothing.
- Four pages, the last with one name and no `Link`, which ends the loop. Only a missing `Link` means the end: a page shorter than `n` does not.

The limits of `n`:

```console runnable
$ curl -si 'localhost:5000/v2/_catalog?n=0' | grep -i -e '^link' -e '^HTTP' -e repositories; curl -s -w ' %{http_code}\n' 'localhost:5000/v2/_catalog?n=1001'; curl -s 'localhost:5000/v2/_catalog?n=1000' | jq '.repositories | length'
HTTP/1.1 200 OK
{"repositories":[]}
{"errors":[{"code":"PAGINATION_NUMBER_INVALID","message":"invalid number of results requested","detail":{"n":1001}}]}
 400
7
```

- **`n=0`**: `200` and an empty list, with no `Link`.
- **`n=1001`**: `400` and **`PAGINATION_NUMBER_INVALID`**, with the `n` in the detail.
- **`n=1000`**: all 7 names.

The docs give the rules (from the docs, *Distribution configuration*, `catalog`):

> When a client does not specify the `n` query parameter, at most 100 entries are returned. When a client requests more than `maxentries` via the `n` query parameter, the server rejects the request with a `400 Bad Request` response and a `PAGINATION_NUMBER_INVALID` error.

`maxentries` defaults to `1000`. The handler (from the source, `registry/handlers/catalog.go` in Distribution v3.1.2, the version in `registry:3`):

```go
	entries := defaultReturnedEntries
	maximumConfiguredEntries := ch.App.Config.Catalog.MaxEntries

	// parse n, if n is negative abort with an error
	if n := q.Get("n"); n != "" {
		parsedMax, err := strconv.Atoi(n)
		if err != nil || parsedMax < 0 {
			ch.Errors = append(ch.Errors, errcode.ErrorCodePaginationNumberInvalid.WithDetail(map[string]string{"n": n}))
			return
		}

		// if a client requests more than it's allowed to receive
		if parsedMax > maximumConfiguredEntries {
			ch.Errors = append(ch.Errors, errcode.ErrorCodePaginationNumberInvalid.WithDetail(map[string]int{"n": parsedMax}))
			return
		}
		entries = parsedMax
	}

	// then enforce entries to be between 0 & maximumConfiguredEntries
	// max(0, min(entries, maximumConfiguredEntries))
	if entries < 0 || entries > maximumConfiguredEntries {
		entries = maximumConfiguredEntries
	}
```

`entries` starts at 100 and is replaced by `n` when there is one. Above `maxentries` is an error, never a shorter page. To see the default of 100, a second registry was filled with `tools/alpine`, `team/multi`, `lab/hand` and 105 more repositories, `many/r001` to `many/r105`, each made by mounting two blobs and putting one manifest:

```console runnable
$ curl -s localhost:5000/v2/_catalog | jq '.repositories | length, .[-1]'; curl -sI localhost:5000/v2/_catalog | tr -d '\r' | grep -i '^link'
100
"many/r099"
```

- **`100`** names, ending at **`many/r099`**: no `n` gives 100 of the 108 repositories.
- The `HEAD` printed no `Link` line, and no line at all. The catalog is registered for `GET` only (from the source, `registry/handlers/catalog.go`):

```go
func catalogDispatcher(ctx *Context, r *http.Request) http.Handler {
	catalogHandler := &catalogHandler{
		Context: ctx,
	}

	return handlers.MethodHandler{
		http.MethodGet: http.HandlerFunc(catalogHandler.GetCatalog),
	}
}
```

`handlers.MethodHandler`, from the gorilla toolkit, answers any other method with `405 Method not allowed`. Use `GET` for lists.

The catalog lists every repository on the registry, so the docs warn: "It is strongly recommended to keep this endpoint behind heightened privilege and avoid exposing it to the internet" (from the docs). Docker Hub does not offer it, and most hosted registries limit it.

Tags page the same way, at `/v2/<name>/tags/list`:

```console runnable
$ curl -si 'localhost:5000/v2/tools/alpine/tags/list?n=2' | grep -i -e '^link' -e tags; curl -s 'localhost:5000/v2/tools/alpine/tags/list?n=2&last=2'; echo; curl -s 'localhost:5000/v2/tools/alpine/tags/list?last=3'; echo
Link: </v2/tools/alpine/tags/list?last=2&n=2>; rel="next"
{"name":"tools/alpine","tags":["1","2"]}
{"name":"tools/alpine","tags":["3","3.22"]}

{"name":"tools/alpine","tags":["3.22","latest"]}
```

- **`n=2`**: tags `1` and `2`, and a `Link` with `last=2&n=2`.
- **`n=2&last=2`**: the next two, `3` and `3.22`.
- **`last=3`** with no `n`: everything after `3`, `3.22` and `latest`. Tags are sorted as strings, so `3.22` comes after `3`.

The tags endpoint treats a large `n` differently (from the source, `registry/handlers/tags.go`):

```go
	limit := -1

	if n := q.Get("n"); n != "" {
		parsedMax, err := strconv.Atoi(n)
		if err != nil || parsedMax < 0 {
			th.Errors = append(th.Errors, errcode.ErrorCodePaginationNumberInvalid.WithDetail(map[string]int{"n": parsedMax}))
			return
		}
		limit = parsedMax
		// Per the OCI distribution-spec, a server MAY return fewer than n
		// results when a Link header is provided for continuation. Clamp to
		// MaxTags instead of rejecting oversized requests.
		if maxTags := th.App.Config.Tags.MaxTags; maxTags > 0 && limit > maxTags {
			limit = maxTags
		}
	}
```

A tags request with `n` above `maxtags` is **clamped** to `maxtags`, with a `Link` to the rest, where the same request to the catalog fails. Without `n`, `limit` stays `-1`, and every tag comes back in one response.

## Manifests: ask for what you can read

A manifest comes in several formats, and the client says which it can read in `Accept` headers. These are the types that matter (from the spec and the image spec):

| Media type | What it is |
| --- | --- |
| `application/vnd.oci.image.index.v1+json` | An OCI index: a list of manifests, one per platform, plus attestations |
| `application/vnd.oci.image.manifest.v1+json` | An OCI manifest: one config and its layers |
| `application/vnd.docker.distribution.manifest.list.v2+json` | Docker's manifest list, the older form of an index |
| `application/vnd.docker.distribution.manifest.v2+json` | Docker's image manifest, the older form of a manifest |

Without an `Accept` header, `registry:3` refuses to send an OCI manifest it has:

```console runnable
$ curl -s localhost:5000/v2/tools/alpine/manifests/1; echo
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"OCI manifest found, but accept header does not support OCI manifests"}]}
```

`MANIFEST_UNKNOWN` and `404`, although the tag exists: the message says the manifest is there and the request did not accept its type. With the types listed, as a `HEAD`:

```console runnable
$ curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1
HTTP/1.1 200 OK
Content-Length: 1025
Content-Type: application/vnd.oci.image.manifest.v1+json
Docker-Content-Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Docker-Distribution-Api-Version: registry/2.0
Etag: "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"
Date: Mon, 05 Oct 2026 04:18:31 GMT
```

- **`-I`** sends `HEAD`: the headers a `GET` would get, without the body.
- **`Content-Type: application/vnd.oci.image.manifest.v1+json`**: of the two types accepted, the tag holds a manifest. On node1, `docker push` of `alpine:3.22` stored the arm64 manifest, not an index.
- **`Docker-Content-Digest`**: the manifest's digest. **`Content-Length: 1025`**: its size. The spec requires both on a `HEAD`: "A successful response MUST contain the digest of the uploaded blob or manifest in the header `Docker-Content-Digest`. A successful response MUST contain the size in bytes of the uploaded blob or manifest in the header `Content-Length`" (from the spec).
- **`Etag`**: the same digest, in quotes, for HTTP caches.

This is how tools resolve a tag to a digest without downloading anything. The manifest itself:

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547",
    "size": 627
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
      "size": 4123084
    }
  ],
  "annotations": {
    "com.docker.official-images.bashbrew.arch": "arm64v8",
    "org.opencontainers.image.base.name": "scratch",
    "org.opencontainers.image.created": "2026-09-17T20:37:26Z",
    "org.opencontainers.image.revision": "32cb3f1f45f4fee15882936c06a264eb9e5130fe",
    "org.opencontainers.image.source": "https://github.com/alpinelinux/docker-alpine.git#32cb3f1f45f4fee15882936c06a264eb9e5130fe:aarch64",
    "org.opencontainers.image.url": "https://hub.docker.com/_/alpine",
    "org.opencontainers.image.version": "3.22.6"
  }
}
```

- **`schemaVersion: 2`** and **`mediaType`**, the type the `Content-Type` header gave.
- **`config`**: a descriptor (type, digest, size) of the image's configuration, a blob of 627 bytes.
- **`layers`**: one descriptor per layer, here a single gzip-compressed tar of 4123084 bytes.
- **`annotations`**: what the Docker official images add, such as `bashbrew.arch: arm64v8`, the `revision` and `source` of the Dockerfile in git, and `version: 3.22.6`.

The digest is the SHA-256 of the exact bytes, and you can check it:

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | sha256sum; curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | jq . | sha256sum; curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | wc -c
2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f  -
e154cb8b643efcabe056b8b177ad2b403e1a03641bca71171a07e5e8ced70935  -
1025
```

- The bytes as served hash to **`2e1a7aa4…`**, the `Docker-Content-Digest`.
- The same JSON through `jq .` hashes to **`e154cb8b…`**: `jq` adds spaces and newlines. Never reformat a manifest before you hash it or push it.
- **`1025`** bytes, the `Content-Length`.

Now `team/multi:1`, built with BuildKit and pushed with its attestation, so it is an index. Ask for it accepting only an OCI **manifest**:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/multi/manifests/1; curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/multi/manifests/1; echo
200
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:84d96f36c59f56a1a5da897ac1a91e1f776a977d3eb6d93ad546f0974ceef96b",
      "size": 668,
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:60e71de36a8966ceecfb72d127c9516da35e5eed09401f0db5c758ffa465ee44",
      "size": 836,
      "annotations": {
        "vnd.docker.reference.digest": "sha256:84d96f36c59f56a1a5da897ac1a91e1f776a977d3eb6d93ad546f0974ceef96b",
        "vnd.docker.reference.type": "attestation-manifest"
      },
      "platform": {
        "architecture": "unknown",
        "os": "unknown"
      }
    }
  ]
}
```

**`200`**, and the body is an **index**, the type the request said it could not read. The index lists two manifests:

- **`84d96f36…`**, with `platform` **`arm64/linux`**: the image.
- **`60e71de3…`**, with platform **`unknown/unknown`** and the annotations `vnd.docker.reference.type: attestation-manifest` and `vnd.docker.reference.digest` pointing at the image: BuildKit's provenance attestation, in *Image provenance and scanning basics* of [[security]].

`*/*` and a Docker type behave like this:

```console runnable
$ curl -s -o /dev/null -w '%{http_code} %{content_type}\n' -H 'Accept: */*' localhost:5000/v2/team/multi/manifests/1; curl -s -o /dev/null -w '%{http_code} %{content_type}\n' -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' localhost:5000/v2/tools/alpine/manifests/1
200 application/vnd.oci.image.index.v1+json
404 application/json
```

- **`Accept: */*`** on `team/multi:1`: `200`, the index. The parser below looks for exact media types, so `*/*` matches nothing, and the index comes anyway.
- **`Accept:`** the Docker manifest type on `tools/alpine:1`: `404`. An OCI manifest needs its own type; the Docker type does not cover it.

Without any `Accept` at all, the index still comes, while the manifest does not:

```console runnable
$ curl -s -w ' %{http_code}\n' localhost:5000/v2/tools/alpine/manifests/1; curl -s -o /dev/null -w '%{http_code} %{content_type}\n' localhost:5000/v2/team/multi/manifests/1
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"OCI manifest found, but accept header does not support OCI manifests"}]}
 404
200 application/vnd.oci.image.index.v1+json
```

The handler explains both (from the source, `registry/handlers/manifests.go`). It first records which types the `Accept` headers name:

```go
	for _, acceptHeader := range r.Header["Accept"] {
		// r.Header[...] is a slice in case the request contains the same header more than once
		// if the header isn't set, we'll get the zero value, which "range" will handle gracefully

		// we need to split each header value on "," to get the full list of "Accept" values (per RFC 2616)
		// https://www.w3.org/Protocols/rfc2616/rfc2616-sec14.html#sec14.1
		for mediaType := range strings.SplitSeq(acceptHeader, ",") {
			if mediaType, _, err = mime.ParseMediaType(mediaType); err != nil {
				continue
			}

			if mediaType == schema2.MediaTypeManifest {
				supports[manifestSchema2] = true
			}
			if mediaType == manifestlist.MediaTypeManifestList {
				supports[manifestlistSchema] = true
			}
			if mediaType == v1.MediaTypeImageManifest {
				supports[ociSchema] = true
			}
			if mediaType == v1.MediaTypeImageIndex {
				supports[ociImageIndexSchema] = true
			}
		}
	}
```

Then it works out the type of what it found, and refuses only some combinations:

```go
	// determine the type of the returned manifest
	manifestType := manifestSchema2
	manifestList, isManifestList := manifest.(*manifestlist.DeserializedManifestList)
	if _, isOCImanifest := manifest.(*ocischema.DeserializedManifest); isOCImanifest {
		manifestType = ociSchema
	} else if isManifestList {
		switch manifestList.MediaType {
		case manifestlist.MediaTypeManifestList:
			manifestType = manifestlistSchema
		case v1.MediaTypeImageIndex:
			manifestType = ociImageIndexSchema
		}
	}

	if manifestType == ociSchema && !supports[ociSchema] {
		imh.Errors = append(imh.Errors, errcode.ErrorCodeManifestUnknown.WithMessage("OCI manifest found, but accept header does not support OCI manifests"))
		return
	}
	if manifestType == ociImageIndexSchema && !supports[ociImageIndexSchema] {
		imh.Errors = append(imh.Errors, errcode.ErrorCodeManifestUnknown.WithMessage("OCI index found, but accept header does not support OCI indexes"))
		return
	}
```

- An OCI manifest decodes as `*ocischema.DeserializedManifest`, so `manifestType` becomes `ociSchema`, and without the OCI manifest type in `Accept` it is refused. That is the `404` above.
- The index check expects an index to decode as `*manifestlist.DeserializedManifestList`. In Distribution v3, an OCI index decodes as `*ocischema.DeserializedImageIndex` (from the source, `manifest/ocischema/index.go`), which is neither type. `manifestType` stays at its default, `manifestSchema2`, no refusal applies, and the index is sent whatever `Accept` says.

The spec says the client "SHOULD include an `Accept` header indicating which manifest content types it supports", and "If the manifest has a `mediaType` field, clients SHOULD reject unless the `mediaType` field's value matches the type specified by the `Content-Type` header" (from the spec). So send every type you can read, and check `Content-Type` before you parse: a registry may send a type you did not ask for.

```quiz
id: accept-index
question: "On `registry:3`, `curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/multi/manifests/1` answers `200`. `team/multi:1` was pushed by BuildKit. What is in the body?"
options:
  - text: "The index, unchanged, although the request accepted only a manifest"
    correct: true
  - text: "The arm64 manifest, picked from the index for the client"
    why: "The registry never picks a platform from an OCI index; that is the client's job."
  - text: "Nothing, because an index with only the manifest type accepted gives 404"
    why: "That is the code's intent, but an OCI index decodes as a type the check doesn't look for, so it is sent anyway."
explain: "`registry:3` refuses an OCI manifest that wasn't accepted, but serves an OCI index to any Accept. Check `Content-Type` before parsing."
```

Two more manifest requests:

```console runnable
$ D=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | tr -d '\r' | awk 'tolower($1)=="docker-content-digest:" {print $2}'); curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept: application/vnd.oci.image.manifest.v1+json' -H "If-None-Match: \"$D\"" localhost:5000/v2/tools/alpine/manifests/1; curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/$D | sha256sum
304
2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f  -
```

- **`If-None-Match`** with the digest in quotes, the `Etag`: **`304`**, no body. The registry checks the tag's digest before it reads the manifest; a client with the manifest cached learns it is still current.
- **`/manifests/sha256:2e1a…`**: a manifest by **digest**. The bytes hash to the same digest. A tag can move; a digest always names the same bytes.

## Blobs

Configs and layers are **blobs**, fetched by digest from the repository. The manifest's two digests are saved to a file, since each command runs in its own shell:

```console runnable
$ M=$(curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1); C=$(echo "$M" | jq -r .config.digest); L=$(echo "$M" | jq -r '.layers[0].digest'); echo "$C $L" > digests.txt; curl -s localhost:5000/v2/tools/alpine/blobs/$C | jq -c '.architecture, .os, .config, .rootfs'
"arm64"
"linux"
{"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["/bin/sh"],"WorkingDir":"/"}
{"type":"layers","diff_ids":["sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500"]}
```

- **`.architecture`** `arm64`, **`.os`** `linux`.
- **`.config`**: what `docker run` uses, `Env`, `Cmd` and `WorkingDir`.
- **`.rootfs.diff_ids`**: one digest per layer, of the **uncompressed** tar. It is not the layer's blob digest `16fc4f52…`, which hashes the compressed bytes.

A `HEAD` on the layer:

```console runnable
$ read C L < digests.txt; curl -sI localhost:5000/v2/tools/alpine/blobs/$L
HTTP/1.1 200 OK
Accept-Ranges: bytes
Cache-Control: max-age=31536000
Content-Length: 4123084
Content-Type: application/octet-stream
Docker-Content-Digest: sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Docker-Distribution-Api-Version: registry/2.0
Etag: "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"
Date: Mon, 05 Oct 2026 04:18:31 GMT
```

- **`Accept-Ranges: bytes`**: the registry serves parts of a blob.
- **`Cache-Control: max-age=31536000`**: one year. The content behind a digest never changes, so caches may keep it.
- **`Content-Length: 4123084`**, the size in the manifest, and **`Content-Type: application/octet-stream`**: a blob is bytes, whatever is in it.

A range, and the whole blob:

```console runnable
$ read C L < digests.txt; curl -s -D - -o first2 -r 0-1 localhost:5000/v2/tools/alpine/blobs/$L | tr -d '\r' | grep -i -e '^HTTP' -e '^content-range' -e '^content-length'; xxd first2; curl -s localhost:5000/v2/tools/alpine/blobs/$L | sha256sum; curl -s localhost:5000/v2/tools/alpine/blobs/$L | tar -tzf - | head -3
HTTP/1.1 206 Partial Content
Content-Length: 2
Content-Range: bytes 0-1/4123084
00000000: 1f8b                                     ..
16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306  -
bin/
bin/arch
bin/ash
```

- **`-r 0-1`** asks for bytes 0 and 1. **`206 Partial Content`**, **`Content-Length: 2`**, and **`Content-Range: bytes 0-1/4123084`**: these two bytes, out of the total. The spec: "A registry SHOULD support the `Range` request header" (from the spec). Clients resume broken downloads this way.
- **`1f8b`**: the two bytes that start every gzip stream.
- The whole blob hashes to its digest, and `tar -tzf` lists Alpine's files. A layer is an ordinary `.tar.gz`.

The same digest from a repository that never pushed it:

```console runnable
$ read C L < digests.txt; curl -s -w ' %{http_code}\n' localhost:5000/v2/lab/a/blobs/$L; docker exec registry ls /var/lib/registry/docker/registry/v2/blobs/sha256/$(echo $L | cut -c8-9)
{"errors":[{"code":"BLOB_UNKNOWN","message":"blob unknown to registry","detail":"sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"}]}
 404
16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
```

`BLOB_UNKNOWN` and `404`, while `ls` shows the blob is in the registry's storage, under `blobs/sha256/16/`. A repository serves only the blobs it links to, in its `_layers` directory, as *Running a registry* showed. Without that rule, anyone allowed to pull one repository could read every blob on the registry, if they knew the digest.

Registries that keep blobs in cloud storage may answer a blob `GET` with a redirect to the storage: "For backends that support it, redirecting is enabled by default" (from the docs, *Distribution configuration*, `redirect`). Scripts should follow redirects, with `curl -L`. Docker Hub uses the same API. With an anonymous token, as in *Docker Hub in depth*, a `HEAD` on the config blob of `alpine:3.22` for arm64:

```console runnable
$ T=$(curl -s 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/alpine:pull' | jq -r .token); curl -sI -H "Authorization: Bearer $T" https://registry-1.docker.io/v2/library/alpine/blobs/sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547 | head -1
HTTP/2 200
```

The same `/v2/<name>/blobs/<digest>` path, with the library's `library/` prefix, and the same `200`.

## Uploading a blob

A push uploads each blob, then the manifest that names them:

```diagram registry-push-sequence
A push, request by request: each missing blob is uploaded or mounted, then the manifest is stored under its tag.
```

An upload starts with a `POST`, which opens an **upload session**:

```console runnable
$ curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | sed 's/_state=[^&]*/_state=…/'
HTTP/1.1 202 Accepted
Content-Length: 0
Docker-Distribution-Api-Version: registry/2.0
Docker-Upload-Uuid: 01a10a48-e581-70df-9a97-8a79156e4460
Location: http://localhost:5000/v2/lab/hand/blobs/uploads/01a10a48-e581-70df-9a97-8a79156e4460?_state=…
Range: 0-0
Date: Mon, 05 Oct 2026 04:18:31 GMT
```

- **`202 Accepted`**: a session was opened, and nothing was stored yet.
- **`Location`**: the session's URL, the `<blob-push-location>`. `01a10a48-…` is the session's ID, also in **`Docker-Upload-Uuid`**. **`_state`**, shortened here, is the session's state, signed with the registry's HTTP secret, as *Running a registry* decoded. "It MUST NOT be assembled manually by clients" (from the spec): always use the URL the registry gave.
- **`Range: 0-0`**: what the registry reports for a session with nothing in it yet.

### In one PUT

The simplest upload sends all the bytes with a `PUT` to the session URL, with the digest they must have:

```console runnable
$ loc=$(curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -si -X PUT -H 'Content-Type: application/octet-stream' --data-binary @note.txt "$loc&digest=sha256:$(sha256sum note.txt | cut -d' ' -f1)" | tr -d '\r'
HTTP/1.1 201 Created
Content-Length: 0
Docker-Content-Digest: sha256:3d520abfde3990f8a5e13d2ecccb5d0fb642d4e1b71a12d4f7da47f05d2ae3ad
Docker-Distribution-Api-Version: registry/2.0
Location: http://localhost:5000/v2/lab/hand/blobs/sha256:3d520abfde3990f8a5e13d2ecccb5d0fb642d4e1b71a12d4f7da47f05d2ae3ad
Date: Mon, 05 Oct 2026 04:18:31 GMT
```

- **`$loc&digest=…`**: the session URL already has a query string, `?_state=…`, so the digest goes after `&`.
- **`Content-Type: application/octet-stream`**, as the spec asks, and **`--data-binary @note.txt`**: the file's bytes as they are.
- **`201 Created`**, the **`Docker-Content-Digest`** the registry computed, and a **`Location`** where the blob can now be fetched.

Leave out `Content-Type`, and curl labels the body `application/x-www-form-urlencoded`, as for a web form:

```console runnable
$ printf 'two\nlines\n' > form.txt; loc=$(curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -s -X PUT --data-binary @form.txt "$loc&digest=sha256:$(sha256sum form.txt | cut -d' ' -f1)"; echo
{"errors":[{"code":"DIGEST_INVALID","message":"provided digest did not match uploaded content","detail":"invalid digest for referenced layer: sha256:3cd2b845bb8a0312bafe8468a196e9d96dd101624a3be01343a7b0a13ca4d26e, content does not match digest"}]}
```

`DIGEST_INVALID`: the registry did not store the bytes that were sent, so their digest doesn't match. The detail names the digest the client asked for. Always send `Content-Type: application/octet-stream`.

### In chunks

A large blob can go in **chunks**, each a `PATCH` with a **`Content-Range`**, the first and last byte it holds. The spec: the range "MUST be inclusive on both ends. The first chunk's range MUST begin with `0`." A 25-byte file, its first 10 bytes:

```console runnable
$ head -c 25 /dev/urandom > big.bin; sha256sum big.bin | cut -d' ' -f1 > big.sha; loc=$(curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); head -c 10 big.bin > c1; curl -si -X PATCH -H 'Content-Type: application/octet-stream' -H 'Content-Range: 0-9' --data-binary @c1 "$loc" | tr -d '\r' | grep -i -e '^HTTP' -e '^range' -e '^location' | sed 's/_state=[^&]*/_state=…/'; echo "$loc" > loc1
HTTP/1.1 202 Accepted
Location: http://localhost:5000/v2/lab/hand/blobs/uploads/01a10a48-e5a4-71b5-adf5-ca51a274f3a8?_state=…
Range: 0-9
```

- **`Content-Range: 0-9`**: bytes 0 to 9, ten bytes.
- **`202 Accepted`**, with **`Range: 0-9`**: the registry has bytes 0 to 9.
- A new **`Location`**, with a new `_state`: the spec says each chunk "SHOULD use the `<blob-push-location>` provided in the response to the previous chunk upload".

A `GET` on the session URL reports how far it got:

```console runnable
$ loc=$(cat loc1); curl -si "$loc" | tr -d '\r' | grep -i -e '^HTTP' -e '^range' -e '^location' | sed 's/_state=[^&]*/_state=…/'
HTTP/1.1 204 No Content
Location: http://localhost:5000/v2/lab/hand/blobs/uploads/01a10a48-e5a4-71b5-adf5-ca51a274f3a8?_state=…
Range: 0-9
```

**`204 No Content`**, `Range: 0-9`, and the current `Location`. A chunk that leaves a gap:

```console runnable
$ loc=$(cat loc1); tail -c 15 big.bin > c2; curl -si -X PATCH -H 'Content-Type: application/octet-stream' -H 'Content-Range: 20-34' --data-binary @c2 "$loc" | tr -d '\r' | grep -i -e '^HTTP' -e '^range' -e errors
HTTP/1.1 416 Requested Range Not Satisfiable
{"errors":[{"code":"RANGE_INVALID","message":"invalid content range"}]}
```

**`416 Requested Range Not Satisfiable`** and **`RANGE_INVALID`**: the registry has bytes 0 to 9, so the next chunk must start at 10. "Chunks MUST be uploaded in order, with the first byte of a chunk being the last chunk's `<end-of-range>` plus one" (from the spec). The session survives. The spec's way back: "To get the current status after a 416 error, issue a `GET` request to a URL `<blob-push-location>`":

```console runnable
$ loc=$(curl -si $(cat loc1) | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); loc=$(curl -si -X PATCH -H 'Content-Type: application/octet-stream' -H 'Content-Range: 10-24' --data-binary @c2 "$loc" | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -si -X PUT "$loc&digest=sha256:$(cat big.sha)" | tr -d '\r' | grep -i -e '^HTTP' -e '^docker-content-digest'; cat big.sha
HTTP/1.1 201 Created
Docker-Content-Digest: sha256:a7c9ba59e6dc578071101392c82ec68a735671679a28f452d4500394308b97b6
a7c9ba59e6dc578071101392c82ec68a735671679a28f452d4500394308b97b6
```

1. The `GET` gives the current `Location`.
2. The last 15 bytes go as **`Content-Range: 10-24`**, right after byte 9.
3. A `PUT` with no body closes the session, with the digest of the **whole** blob: "The closing `PUT` request MUST include the `<digest>` of the whole blob (not the final chunk)" (from the spec).

`201 Created`, and the digest matches the file's.

### Cancelled, in one POST, or mounted

A session that is no longer wanted is cancelled with `DELETE`:

```console runnable
$ loc=$(curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -s -o /dev/null -w '%{http_code}\n' -X DELETE "$loc"; curl -s -w ' %{http_code}\n' "$loc"
204
{"errors":[{"code":"BLOB_UPLOAD_UNKNOWN","message":"blob upload unknown to registry","detail":"blob upload unknown"}]}
 404
```

**`204`**, and the session is gone: a `GET` on its URL gives **`BLOB_UPLOAD_UNKNOWN`** and `404`. A client that gives up should do this; otherwise the session's files stay until upload purging removes them.

The spec also allows a **single POST** with the bytes and `?digest=`, but "Registries MAY support pushing blobs using a single POST request" (from the spec):

```console runnable
$ printf 'one request\n' > one.txt; curl -si -X POST -H 'Content-Type: application/octet-stream' --data-binary @one.txt "localhost:5000/v2/lab/hand/blobs/uploads/?digest=sha256:$(sha256sum one.txt | cut -d' ' -f1)" | tr -d '\r' | grep -i -e '^HTTP' -e '^location' | sed 's/_state=[^&]*/_state=…/'; curl -s -o /dev/null -w '%{http_code}\n' -I localhost:5000/v2/lab/hand/blobs/sha256:$(sha256sum one.txt | cut -d' ' -f1)
HTTP/1.1 202 Accepted
Location: http://localhost:5000/v2/lab/hand/blobs/uploads/01a10a48-e5df-7949-a852-66a40384a8a6?_state=…
404
```

`registry:3` doesn't. It answers **`202`** with a session URL, as for an empty `POST`, and the `HEAD` on the blob gives **`404`**: the bytes in the body were dropped. The spec covers this: such registries "SHOULD return a `202 Accepted` status code and `Location` header and clients SHOULD proceed with a subsequent PUT request". A client must check for `201`, not just for success.

When the blob is already on the registry, in another repository, one request **mounts** it: the new repository links to the existing blob, and no bytes travel. This is what `docker push` prints as `Mounted from`:

```console runnable
$ N=sha256:$(sha256sum note.txt | cut -d' ' -f1); curl -si -X POST "localhost:5000/v2/lab/other/blobs/uploads/?mount=$N&from=lab/hand" | tr -d '\r' | grep -i -e '^HTTP' -e '^location'; curl -si -X POST "localhost:5000/v2/lab/third/blobs/uploads/?mount=$N&from=lab/a" | tr -d '\r' | grep -i -e '^HTTP' -e '^location' | sed 's/_state=[^&]*/_state=…/'
HTTP/1.1 201 Created
Location: http://localhost:5000/v2/lab/other/blobs/sha256:3d520abfde3990f8a5e13d2ecccb5d0fb642d4e1b71a12d4f7da47f05d2ae3ad
HTTP/1.1 202 Accepted
Location: http://localhost:5000/v2/lab/third/blobs/uploads/01a10a48-e5ee-7e37-b83a-876696d5dfbe?_state=…
```

- **`mount=…&from=lab/hand`**: `lab/hand` has the blob. **`201 Created`**, and the blob's `Location` in `lab/other`.
- **`from=lab/a`**: `lab/a` doesn't have it. **`202 Accepted`** and a session URL: the mount failed, and an ordinary upload began instead. "If a registry does not support cross-repository mounting or is unable to mount the requested blob, it SHOULD return a `202`" (from the spec).

```quiz
id: mount-202
question: "A push sends `POST /v2/app/blobs/uploads/?mount=sha256:…&from=base` and gets `202 Accepted` with a `Location`. What should it do?"
options:
  - text: "Upload the blob to that Location: the mount didn't happen"
    correct: true
  - text: "Nothing, the blob is mounted"
    why: "A successful mount is `201 Created`, with the blob's own Location."
  - text: "Wait, the registry is copying the blob in the background"
    why: "A `202` with a session URL is an empty upload session; nothing is copied."
explain: "`201` means mounted. `202` means a new upload session, the same as a plain POST."
```

```quiz
id: chunk-416
question: "A chunked upload sent `Content-Range: 0-9`, then `Content-Range: 20-34`, and got `416`. What now?"
options:
  - text: "`GET` the session URL, read `Range: 0-9`, and send the next chunk from byte 10"
    correct: true
  - text: "Start a new upload: a 416 ends the session"
    why: "The session survives a 416. In the lesson, the same session took bytes 10 to 24 and finished."
  - text: "Send the same chunk again until it's accepted"
    why: "It will never be accepted: it doesn't start right after the last byte the registry has."
explain: "Chunks go in order, each starting one byte after the last. The `GET` gives the current `Range` and `Location`."
```

## Pushing a manifest

The blobs are in; the manifest names them. This script writes an OCI manifest for `note.txt`, a markdown file, with the **empty config**, the two bytes `{}`:

```console runnable
$ cat mkmanifest.sh
#!/bin/sh
# mkmanifest.sh: an OCI manifest for note.txt, with the empty config
printf '{}' > empty.json
cat > manifest.json <<EOF
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json","artifactType":"text/markdown","config":{"mediaType":"application/vnd.oci.empty.v1+json","digest":"sha256:$(sha256sum empty.json | cut -d' ' -f1)","size":2},"layers":[{"mediaType":"text/markdown","digest":"sha256:$(sha256sum note.txt | cut -d' ' -f1)","size":$(wc -c < note.txt),"annotations":{"org.opencontainers.image.title":"note.txt"}}]}
EOF
```

- **`printf '{}'`** writes the empty config without a newline, so its digest is the one the image spec gives for it, `44136fa3…`.
- **`<<EOF`** without quotes, so the shell fills in the `$(…)` digests and the size.

```console runnable
$ sh mkmanifest.sh; jq . manifest.json; sha256sum manifest.json
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "text/markdown",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2
  },
  "layers": [
    {
      "mediaType": "text/markdown",
      "digest": "sha256:3d520abfde3990f8a5e13d2ecccb5d0fb642d4e1b71a12d4f7da47f05d2ae3ad",
      "size": 34,
      "annotations": {
        "org.opencontainers.image.title": "note.txt"
      }
    }
  ]
}
dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d  manifest.json
```

- **`artifactType: text/markdown`**: this manifest is not an image. *OCI artifacts and referrers* is about such manifests.
- **`config`**: `application/vnd.oci.empty.v1+json`, 2 bytes.
- **`layers`**: `note.txt`, 34 bytes, with the type `text/markdown` and the title annotation, which oras uses as the file name.
- The file hashes to **`dc317d46…`**, which will be the manifest's digest.

The config blob is not uploaded yet. Push the manifest anyway, with its media type as `Content-Type`:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @manifest.json localhost:5000/v2/lab/hand/manifests/v1; echo
{"errors":[{"code":"MANIFEST_BLOB_UNKNOWN","message":"blob unknown to registry","detail":"sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"}]}
```

**`MANIFEST_BLOB_UNKNOWN`**, with the missing config's digest: the registry checks that every blob a manifest names is in this repository before it accepts it. Upload the config, then push again:

```console runnable
$ loc=$(curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/octet-stream' --data-binary @empty.json "$loc&digest=sha256:$(sha256sum empty.json | cut -d' ' -f1)"; curl -si -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @manifest.json localhost:5000/v2/lab/hand/manifests/v1 | tr -d '\r'; sha256sum manifest.json
201
HTTP/1.1 201 Created
Docker-Content-Digest: sha256:dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d
Docker-Distribution-Api-Version: registry/2.0
Location: http://localhost:5000/v2/lab/hand/manifests/sha256:dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d
Date: Mon, 05 Oct 2026 04:18:32 GMT
Content-Length: 0

dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d  manifest.json
```

- **`201`** for the config's upload.
- **`201 Created`** for the manifest, with **`Docker-Content-Digest: sha256:dc317d46…`**, the hash of `manifest.json` as sent. "The registry MUST store the manifest in the exact byte representation provided by the client" (from the spec).
- **`Location`** names the manifest by digest, not by the tag `v1`.

The `Content-Type` must agree with the manifest's own `mediaType`:

```console runnable
$ curl -s -w ' %{http_code}\n' -X PUT -H 'Content-Type: application/vnd.docker.distribution.manifest.v2+json' --data-binary @manifest.json localhost:5000/v2/lab/hand/manifests/v2
{"errors":[{"code":"MANIFEST_INVALID","message":"manifest invalid","detail":"mediaType in manifest should be 'application/vnd.docker.distribution.manifest.v2+json' not 'application/vnd.oci.image.manifest.v1+json'"}]}
 400
```

**`MANIFEST_INVALID`** and `400`: the request said Docker's manifest type, and the body says OCI. "If a manifest includes a `mediaType` field, clients MUST set the `Content-Type` header to the value specified by the `mediaType` field" (from the spec).

The spec lets a registry take several tags in one push by digest, with `?tag=`, and says a registry that does "MUST include an `OCI-Tag` response header … for each accepted tag":

```console runnable
$ D=sha256:$(sha256sum manifest.json | cut -d' ' -f1); curl -si -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @manifest.json "localhost:5000/v2/lab/hand/manifests/$D?tag=v2&tag=v3" | tr -d '\r' | grep -i -e '^HTTP' -e '^oci-tag' -e '^location'; curl -s localhost:5000/v2/lab/hand/tags/list
HTTP/1.1 201 Created
Location: http://localhost:5000/v2/lab/hand/manifests/sha256:dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d
{"name":"lab/hand","tags":["v1"]}
```

`201 Created`, but no `OCI-Tag` header, and the tag list still holds only `v1`: `registry:3` ignores `?tag=`. The push by digest stored the manifest, untagged. A client that uses `?tag=` must check for `OCI-Tag` and fall back to one `PUT` per tag.

Manifests have a size limit. The spec: "Client and registry implementations SHOULD expect to be able to support manifest pushes of at least 4 megabytes", and a registry over its limit "SHOULD respond … with a response code `413 Payload Too Large`". A manifest with a 4.2 MB annotation:

```console runnable
$ printf '%4200000s' '' | tr ' ' a > pad.txt; jq -c --rawfile big pad.txt '.annotations = {"lab.padding": $big}' manifest.json > huge.json; wc -c < huge.json; curl -s -w ' %{http_code}\n' -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @huge.json localhost:5000/v2/lab/hand/manifests/huge | cut -c1-200
4200486
{"errors":[{"code":"MANIFEST_INVALID","message":"manifest invalid","detail":"http: request body too large"}]}
 400
```

- **`4200486`** bytes: the manifest plus 4,200,000 `a`s in an annotation, put in with `jq --rawfile`.
- **`400`** and **`MANIFEST_INVALID`**, with the detail **`http: request body too large`**, not the `413` the spec asks for. The handler reads at most `maxManifestBodySize` (from the source, `registry/handlers/manifests.go`):

```go
	maxManifestBodySize = 4 * 1024 * 1024
```

4 MiB, 4194304 bytes. Docker Hub and other registries have their own limits; keep manifests small, and put large data in blobs.

## Where the URLs point

The `Location` headers so far began with `http://localhost:5000`. The registry builds them from the request:

```console runnable
$ curl -si -X POST -H 'Host: registry.example.com' localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | grep -i '^location' | sed 's/_state=[^&]*/_state=…/'
Location: http://registry.example.com/v2/lab/hand/blobs/uploads/01a10a4a-963a-7d80-a3aa-09b9857dc204?_state=…
```

With **`Host: registry.example.com`**, the upload URL points at `http://registry.example.com`. Behind a proxy that changes the `Host` header, or that ends TLS, clients would follow URLs that point the wrong way. Two settings fix that (from the docs, *Distribution configuration*, `http`):

- **`host`**: "A fully-qualified URL for an externally-reachable address for the registry. If present, it is used when creating generated URLs. Otherwise, these URLs are derived from client requests."
- **`relativeurls`**: "If `true`, the registry returns relative URLs in Location headers. The client is responsible for resolving the correct URL."

The same registry, restarted with `REGISTRY_HTTP_HOST` set, and two limits from the previous sections, `maxtags` 2 and `maxentries` 3:

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v apireg:/var/lib/registry -e REGISTRY_HTTP_HOST=https://registry.example.com -e REGISTRY_TAGS_MAXTAGS=2 -e REGISTRY_CATALOG_MAXENTRIES=3 registry:3 >/dev/null; sleep 2; curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | grep -i '^location' | sed 's/_state=[^&]*/_state=…/'
Location: https://registry.example.com/v2/lab/hand/blobs/uploads/01a10a4a-9f40-7eac-8185-197c237f2572?_state=…
```

The `Location` now starts with **`https://registry.example.com`**, whatever the request said. The limits:

```console runnable
$ curl -si 'localhost:5000/v2/tools/alpine/tags/list?n=5' | tr -d '\r' | grep -i -e '^link' -e tags; curl -s -w ' %{http_code}\n' 'localhost:5000/v2/_catalog?n=4'; curl -s localhost:5000/v2/_catalog | jq -c '.repositories | length'
Link: </v2/tools/alpine/tags/list?last=2&n=2>; rel="next"
{"name":"tools/alpine","tags":["1","2"]}
{"errors":[{"code":"PAGINATION_NUMBER_INVALID","message":"invalid number of results requested","detail":{"n":4}}]}
 400
3
```

- **`tags/list?n=5`**: two tags and a `Link` to the rest, the clamping `tags.go` does.
- **`_catalog?n=4`**, above `maxentries`: **`400`**, `PAGINATION_NUMBER_INVALID`.
- **`_catalog`** with no `n`: **`3`** names. The 100 a request gets by default is cut to `maxentries`.

And with `relativeurls`:

```console runnable
$ docker rm -f registry >/dev/null; docker run -d --name registry -p 5000:5000 -v apireg:/var/lib/registry -e REGISTRY_HTTP_RELATIVEURLS=true registry:3 >/dev/null; sleep 2; curl -si -X POST localhost:5000/v2/lab/hand/blobs/uploads/ | tr -d '\r' | grep -i '^location' | sed 's/_state=[^&]*/_state=…/'
Location: /v2/lab/hand/blobs/uploads/01a10a4a-a849-7da0-b591-69679700b6d2?_state=…
```

**`Location: /v2/lab/hand/…`**: only the path. The spec allows both: "The `<blob-push-location>` MAY be absolute (containing the protocol and/or hostname), or it MAY be relative (containing just the URL path)." A client must resolve a relative one against the URL it called.

## The same answers from crane

Tools use these requests. crane, from go-containerregistry, agrees with `curl`:

```console runnable
$ crane digest --insecure localhost:5000/team/multi:1; curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/team/multi/manifests/1 | tr -d '\r' | grep -i docker-content-digest; crane ls --insecure localhost:5000/tools/alpine; crane manifest --insecure localhost:5000/lab/hand:v1 | sha256sum
sha256:8f11d19acdab002640e537837a090da9e92d5c2176958f3dba3a53f81043c290
Docker-Content-Digest: sha256:8f11d19acdab002640e537837a090da9e92d5c2176958f3dba3a53f81043c290
1
2
3
3.22
latest
dc317d46f34454543dd4e52490e3e9552df480eb7d9137ba13bbd0e644daef3d  -
```

- **`crane digest`** of `team/multi:1` prints the index's digest, the `Docker-Content-Digest` of a `HEAD` with the index type.
- **`crane ls`** is `tags/list`, all five tags.
- **`crane manifest`** of `lab/hand:v1` hashes to **`dc317d46…`**, the manifest pushed with curl, byte for byte.

On a registry with authentication, each request also carries credentials: `-u user:password` for htpasswd, as in *TLS and authentication*, or a bearer token for registries such as Docker Hub, requested with the scope `repository:<name>:pull,push`.

```quiz
id: paging-end
question: "A script reads `/v2/_catalog?n=100` and follows the pages. When does it have every repository?"
options:
  - text: "When a response comes without a `Link` header"
    correct: true
  - text: "When a page has fewer than 100 names"
    why: "A registry may return fewer than `n` and still send a `Link`; only a missing `Link` means the end."
  - text: "When a page repeats the previous page's last name"
    why: "Pages continue after `last`; a correct registry never repeats a name."
explain: "Follow `Link` until there is none. On `registry:3`, an `n` above `maxentries` is an error on the catalog, and is clamped on tags."
```

## Practice

```exercise
id: digest-of
title: Resolve a tag to a digest
prompt: |
  Write `~/lab/reg/digest-of.sh`, which takes a repository and a tag, and prints the digest the registry at `localhost:5000` has for it, such as `sha256:2e1a…`. It must work for single manifests and for indexes, and must not download the manifest. The checks compare it with `crane digest`.
file: /home/learner/lab/reg/digest-of.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: digest-of.sh REPOSITORY TAG
  repo=$1 tag=$2
lint:
  - name: Uses a HEAD request
    match: (curl[^\n]*\s(-[a-zA-Z]*I[a-zA-Z]*|--head)\b|-X\s*HEAD)
  - name: Accepts OCI indexes
    match: application/vnd\.oci\.image\.index\.v1\+json
before: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
  mkdir -p /home/learner/lab/reg/multi && printf 'FROM alpine:3.22\nRUN echo multi > /multi\n' > /home/learner/lab/reg/multi/Dockerfile
  docker build -q -t localhost:5000/team/multi:1 /home/learner/lab/reg/multi >/dev/null && docker push -q localhost:5000/team/multi:1 >/dev/null
checks:
  - name: The digest of team/api:1, a manifest
    run: '[ "$(sh /home/learner/lab/reg/digest-of.sh team/api 1)" = "$(crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
  - name: The digest of team/multi:1, an index
    run: '[ "$(sh /home/learner/lab/reg/digest-of.sh team/multi 1)" = "$(crane digest --insecure localhost:5000/team/multi:1)" ] && echo same'
    expect: same
setup: mkdir -p /home/learner/lab/reg
solution: |
  #!/bin/sh
  # usage: digest-of.sh REPOSITORY TAG
  repo=$1 tag=$2
  curl -sI \
    -H 'Accept: application/vnd.oci.image.index.v1+json' \
    -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' \
    -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
    "http://localhost:5000/v2/$repo/manifests/$tag" |
    tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}'
```

```exercise
id: every-repository
title: List every repository, two at a time
prompt: |
  Write `~/lab/reg/catalog.sh`, which prints every repository on the registry at `localhost:5000`, one per line. It must ask for pages of two (`n=2`) and follow the `Link` header until a response has none. The check compares its output with one request for up to 1000 names.
file: /home/learner/lab/reg/catalog.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: catalog.sh
  url='/v2/_catalog?n=2'
lint:
  - name: Asks for pages of two
    match: n=2
  - name: Reads the Link header
    match: '[Ll]ink'
before: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  for r in a b c d e; do docker tag alpine:3.22 localhost:5000/page/$r:1 && docker push -q localhost:5000/page/$r:1 >/dev/null; done
checks:
  - name: It prints every repository, in order
    run: '[ "$(sh /home/learner/lab/reg/catalog.sh)" = "$(curl -s "localhost:5000/v2/_catalog?n=1000" | jq -r ".repositories[]")" ] && echo same'
    expect: same
  - name: It printed more than one page
    run: '[ "$(sh /home/learner/lab/reg/catalog.sh | wc -l)" -gt 2 ] && echo pages'
    expect: pages
setup: mkdir -p /home/learner/lab/reg
solution: |
  #!/bin/sh
  # usage: catalog.sh
  url='/v2/_catalog?n=2'
  while [ -n "$url" ]; do
    r=$(curl -si "localhost:5000$url" | tr -d '\r')
    echo "$r" | tail -1 | jq -r '.repositories[]'
    url=$(echo "$r" | sed -n 's/^Link: <\(.*\)>; rel="next"/\1/p')
  done
```

```task
id: hand-push
title: Push an artifact with curl
goal: |
  Push `~/lab/reg/note.txt` to the registry on port 5000 as **notes/readme:v1**, with curl only. The manifest is an OCI manifest with the artifactType **text/markdown**, the empty config (`application/vnd.oci.empty.v1+json`, the 2 bytes `{}`), and one layer: the file, with the media type **text/markdown** and the annotation `org.opencontainers.image.title` set to **note.txt**.
hints:
  - "Each blob: `POST /v2/notes/readme/blobs/uploads/`, then PUT the bytes to the Location with `&digest=sha256:…` and `Content-Type: application/octet-stream`."
  - "`printf '{}'` makes the empty config without a newline."
  - "Then PUT the manifest to `/v2/notes/readme/manifests/v1` with `Content-Type: application/vnd.oci.image.manifest.v1+json`."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg
  printf 'Deploy with docker compose up -d.\n' > /home/learner/lab/reg/note.txt
checks:
  - name: notes/readme:v1 is a text/markdown artifact
    run: oras manifest fetch --plain-http localhost:5000/notes/readme:v1 | jq -r '.artifactType, .config.mediaType'
    expect: |-
      text/markdown
      application/vnd.oci.empty.v1+json
  - name: Its layer is note.txt
    run: '[ "$(oras manifest fetch --plain-http localhost:5000/notes/readme:v1 | jq -r ".layers[0].digest")" = "sha256:$(sha256sum /home/learner/lab/reg/note.txt | cut -d" " -f1)" ] && echo same'
    expect: same
  - name: oras pulls it back as note.txt
    run: rm -rf /tmp/.notes && oras pull --plain-http -o /tmp/.notes localhost:5000/notes/readme:v1 >/dev/null && cat /tmp/.notes/note.txt
    expect: Deploy with docker compose up -d.
solution: |
  cd /home/learner/lab/reg
  R=localhost:5000/v2/notes/readme
  upload() {
    loc=$(curl -si -X POST $R/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}')
    curl -s -X PUT -H 'Content-Type: application/octet-stream' --data-binary @"$1" "$loc&digest=sha256:$(sha256sum "$1" | cut -d' ' -f1)"
  }
  printf '{}' > empty.json
  upload empty.json
  upload note.txt
  cat > manifest.json <<EOF
  {"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json","artifactType":"text/markdown","config":{"mediaType":"application/vnd.oci.empty.v1+json","digest":"sha256:$(sha256sum empty.json | cut -d' ' -f1)","size":2},"layers":[{"mediaType":"text/markdown","digest":"sha256:$(sha256sum note.txt | cut -d' ' -f1)","size":$(wc -c < note.txt),"annotations":{"org.opencontainers.image.title":"note.txt"}}]}
  EOF
  curl -s -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @manifest.json $R/manifests/v1
```

```task
id: resume-upload
title: Finish an upload someone started
goal: |
  An upload of `~/lab/reg/blob.bin`, 25 bytes, to the repository **notes/chunks** was started and stopped partway. Its session URL is in `~/lab/reg/upload.url`. Finish **that** session: find out how many bytes the registry has, send the rest with a `PATCH`, and close it with a `PUT` and the digest of the whole file. Do not start a new upload.
hints:
  - "`curl -si \"$(cat ~/lab/reg/upload.url)\"` answers `204` with `Range: 0-<last byte>` and the current Location."
  - "Send the remaining bytes with `Content-Type: application/octet-stream` and `Content-Range: <first>-24` to that Location; `tail -c` cuts the end of a file."
  - "Close it with `PUT` to the Location from the PATCH, plus `&digest=sha256:` and the file's hash."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  mkdir -p /home/learner/lab/reg && cd /home/learner/lab/reg
  head -c 25 /dev/urandom > blob.bin
  loc=$(curl -si -X POST localhost:5000/v2/notes/chunks/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}')
  echo "$loc" > upload.url
  head -c 10 blob.bin | curl -s -o /dev/null -X PATCH -H 'Content-Type: application/octet-stream' -H 'Content-Range: 0-9' --data-binary @- "$loc"
checks:
  - name: notes/chunks has blob.bin
    run: curl -s -o /dev/null -w '%{http_code}\n' -I localhost:5000/v2/notes/chunks/blobs/sha256:$(sha256sum /home/learner/lab/reg/blob.bin | cut -d' ' -f1)
    expect: "200"
  - name: The session in upload.url is closed
    run: curl -s -o /dev/null -w '%{http_code}\n' "$(cat /home/learner/lab/reg/upload.url)"
    expect: "404"
  - name: It was closed with a PUT, not cancelled
    run: id=$(sed 's|.*/uploads/||; s|?.*||' /home/learner/lab/reg/upload.url); docker logs registry 2>&1 | grep -qE "http.request.method=PUT http.request.remoteaddr=[^ ]* http.request.uri=\"?/v2/notes/chunks/blobs/uploads/$id" && echo closed
    expect: closed
solution: |
  cd /home/learner/lab/reg
  answer=$(curl -si "$(cat upload.url)" | tr -d '\r')
  loc=$(echo "$answer" | awk 'tolower($1) == "location:" {print $2}')
  have=$(echo "$answer" | awk 'tolower($1) == "range:" {split($2, r, "-"); print r[2] + 1}')
  tail -c +$((have + 1)) blob.bin > rest.bin
  loc=$(curl -si -X PATCH -H 'Content-Type: application/octet-stream' -H "Content-Range: $have-24" --data-binary @rest.bin "$loc" | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}')
  curl -s -X PUT "$loc&digest=sha256:$(sha256sum blob.bin | cut -d' ' -f1)"
```

```mistakes Common mistakes
- **No Accept header, or too few types.** `registry:3` answers 404 for an OCI manifest it has. List every type you can read, and check `Content-Type` on the answer: an index can come even when you didn't ask for one.
- **Reading only the first page.** Follow the `Link` header until there is none; a short page is not the end.
- **Hashing reformatted JSON.** A digest covers the exact bytes; `jq` output hashes to something else.
- **Parsing every error as JSON.** A path no route matches gets Go's plain-text `404 page not found`.
- **Trusting the message of an error.** `DIGEST_INVALID` says "did not match uploaded content" even for a GET with a short digest; the `detail` has the reason.
- **Uploading without `Content-Type: application/octet-stream`.** curl's default form type makes the registry store something else, and the digest fails.
- **Building the upload URL by hand.** Use the `Location` the registry returned, with its `_state`, and add the digest with `&`.
- **Taking `202` for success.** A single POST with `?digest=` or a failed mount answers `202`: an empty session, and the blob is not there yet.
- **Counting on `?tag=` or a big manifest.** `registry:3` ignores `?tag=` (no `OCI-Tag` header), and refuses manifests over 4 MiB with `400`, not `413`.
- **Absolute URLs behind a proxy.** Set `http.host` or `relativeurls`, or `Location` headers follow the request's `Host`.
```
