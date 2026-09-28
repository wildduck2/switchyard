---
id: registry-http-api
title: The registry HTTP API
summary: "Every registry, from Docker Hub to the one on your node, speaks the same HTTP API, the OCI Distribution specification. [[images-and-registries]] listed tags with curl. Now use the rest: page through catalogs and tags, ask for a manifest in a format the registry agrees to send, resolve a tag to a digest without downloading anything, read blobs, and push an artifact with nothing but curl."
minutes: 20
objectives:
  - Page through repositories and tags with the n and last parameters and the Link header
  - Fetch manifests and indexes with the right Accept headers, and resolve a tag to its digest with HEAD
  - Upload blobs and a manifest by hand, and read the registry's error codes
sources:
  - title: OCI Distribution specification
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md
  - title: "Distribution: HTTP API V2"
    url: https://distribution.github.io/distribution/spec/api/
resources:
  - title: OCI image manifest specification
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
    kind: reference
    note: "The fields of a manifest, and the media types of configs and layers."
  - title: crane
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: tool
    note: "A command line client for the same API: ls, digest, manifest, blob, copy."
  - title: regclient
    url: https://github.com/regclient/regclient
    kind: tool
    note: "regctl, another registry client, handy for scripts."
---

## The endpoints

A registry has a small API under `/v2/`. Everything `docker pull` and `docker push` do is a sequence of these requests:

| Request | What it does |
| --- | --- |
| `GET /v2/` | Checks the API and your credentials: `200`, or `401` with how to log in |
| `GET /v2/_catalog` | Lists repositories |
| `GET /v2/<name>/tags/list` | Lists a repository's tags |
| `GET` or `HEAD /v2/<name>/manifests/<tag or digest>` | Fetches a manifest, or with HEAD only its digest and type |
| `PUT /v2/<name>/manifests/<tag or digest>` | Stores a manifest |
| `DELETE /v2/<name>/manifests/<digest>` | Deletes one, as the next lesson shows |
| `GET` or `HEAD /v2/<name>/blobs/<digest>` | Fetches a layer or config |
| `POST`, `PATCH`, `PUT /v2/<name>/blobs/uploads/…` | Uploads a blob |
| `GET /v2/<name>/referrers/<digest>` | Lists the artifacts attached to a manifest, as the lesson on OCI artifacts shows |

Errors come back as JSON with a code, the same on every registry:

```console
$ curl -s localhost:5000/v2/nope/x/tags/list
{"errors":[{"code":"NAME_UNKNOWN","message":"repository name not known to registry","detail":{"name":"nope/x"}}]}
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/lab/b/manifests/9
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"manifest unknown","detail":"unknown tag=9"}]}
```

## Paging through lists

A registry with thousands of repositories does not send them all at once. `n` asks for a page size; when there is more, the `Link` header gives the URL of the next page, which continues after `last`:

```console
$ curl -si 'localhost:5000/v2/_catalog?n=2'
HTTP/1.1 200 OK
Content-Type: application/json
Link: </v2/_catalog?last=lab%2Fb&n=2>; rel="next"

{"repositories":["lab/a","lab/b"]}
$ curl -s 'localhost:5000/v2/_catalog?n=2&last=lab/b'
{"repositories":["lab/c","lab/d"]}
```

Tags page the same way, at `/v2/<name>/tags/list?n=2`. When a response has no `Link` header, it is the last page. A script that reads only the first page misses the rest without any error.

The catalog is often not available: Docker Hub answers `401` even with a token, and most hosted registries do the same. There, you list repositories through the provider's own API.

## Manifests: ask for what you accept

A manifest comes in several formats, and the client says which ones it understands in `Accept` headers. Leave them out, and registry:3 does not send an OCI manifest at all:

```console
$ curl -s localhost:5000/v2/tools/alpine/manifests/1
{"errors":[{"code":"MANIFEST_UNKNOWN","message":"OCI manifest found, but accept header does not support OCI manifests"}]}
```

List every type you can handle. Those that matter today:

| Media type | What it is |
| --- | --- |
| `application/vnd.oci.image.index.v1+json` | An OCI index: a list of manifests, one per platform, plus attestations |
| `application/vnd.oci.image.manifest.v1+json` | An OCI manifest: one config and its layers |
| `application/vnd.docker.distribution.manifest.list.v2+json` | Docker's older manifest list, the same idea as an index |
| `application/vnd.docker.distribution.manifest.v2+json` | Docker's older manifest |

A **HEAD** request returns the headers without the body: the type, and in `Docker-Content-Digest` the digest. It is how tools resolve a tag to a digest:

```console
$ curl -sI -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' \
    localhost:5000/v2/tools/alpine/manifests/1
HTTP/1.1 200 OK
Content-Length: 1025
Content-Type: application/vnd.oci.image.manifest.v1+json
Docker-Content-Digest: sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
Docker-Distribution-Api-Version: registry/2.0
Etag: "sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d"
```

The digest is the SHA-256 of the manifest's exact bytes, so you can check it yourself:

```console
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/tools/alpine/manifests/1 | sha256sum
260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d  -
```

Reformat the JSON, even by one space, and the digest changes: never pipe a manifest through `jq` before hashing or pushing it. An image built with BuildKit, with its attestations, is an **index**: ask with only the manifest type and you get `404`. [[under-the-hood]] read indexes and manifests field by field.

```quiz
id: accept-404
question: "`curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' …/manifests/1` answers `404`, but `docker pull` of the same tag works. Why?"
options:
  - text: "The tag points to an index, a type the request did not accept"
    correct: true
  - text: "HEAD requests are not allowed on manifests"
    why: "HEAD is how tools resolve digests; it works on every registry."
  - text: "curl needs to log in first"
    why: "A missing login gives 401, not 404."
explain: "Accept every type you can read, index included."
```

## Blobs

Configs and layers are **blobs**, fetched by digest. A config is JSON; a layer is a gzip-compressed tar, so its first bytes are gzip's `1f 8b`:

```console
$ curl -s localhost:5000/v2/tools/alpine/blobs/sha256:33bee74c45f307e3268adc2010c0f55c48e7a6041e12cd12432bb1a46e498e43 | jq -c .config
{"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["/bin/sh"],"WorkingDir":"/"}
$ curl -s -r 0-1 localhost:5000/v2/tools/alpine/blobs/sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00 | xxd
00000000: 1f8b                                     ..
```

A blob is served only in repositories that link to it: the same digest under a repository that never pushed it gives `404`, although it is on disk. Registries that store blobs in a cloud bucket answer blob GETs with a `307` redirect to the bucket, so follow redirects with `curl -L`.

## Pushing by hand

A push uploads each blob, then the manifest that names them. Uploading a blob takes two requests: a POST that starts an upload and returns its URL in `Location`, and a PUT of the bytes to that URL with the digest they must have:

```diagram registry-push-sequence
A push, request by request: each missing blob is uploaded or mounted, then the manifest is stored under its tag.
```

```sh
R=localhost:5000/v2/lab/hand
loc=$(curl -si -X POST $R/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}')
curl -si -X PUT -H 'Content-Type: application/octet-stream' --data-binary @hello.txt \
  "$loc&digest=sha256:$(sha256sum hello.txt | cut -d' ' -f1)"
```

```console
HTTP/1.1 201 Created
Docker-Content-Digest: sha256:a413818bef46c4137cd0f93e3e3a5f076c93203564e31e0fd8f6683854be575b
Location: http://localhost:5000/v2/lab/hand/blobs/sha256:a413818bef46c4137cd0f93e3e3a5f076c93203564e31e0fd8f6683854be575b
```

The `Location` of the upload already has a query string, `?_state=…`, which is why the digest is added with `&`. Send the `Content-Type` header: without it, curl sends the bytes as a form, the registry reads them as form fields, and what it stores no longer matches:

```console
{"errors":[{"code":"DIGEST_INVALID","message":"provided digest did not match uploaded content",…}]}
```

When another repository on the same registry already has the blob, one request **mounts** it instead of uploading it again. This is what `docker push` reports as `Mounted from`:

```console
$ curl -si -X POST "localhost:5000/v2/lab/other/blobs/uploads/?mount=$digest&from=lab/hand" | head -1
HTTP/1.1 201 Created
```

Last, the manifest, with its own media type as `Content-Type`. The registry checks that every blob it names is there:

```console
$ curl -s -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @manifest.json localhost:5000/v2/lab/hand/manifests/v1
{"errors":[{"code":"MANIFEST_BLOB_UNKNOWN","message":"blob unknown to registry","detail":"sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"}]}
```

Once the config blob is uploaded too, the same PUT returns `201 Created` and the manifest's digest.

On a registry with authentication, each request also carries the credentials: `-u user:password` for htpasswd, or a bearer token for registries like Docker Hub, requested with the scope `repository:<name>:pull,push`, as the lesson on Docker Hub did for pulls.

## Practice

```exercise
id: digest-of
title: Resolve a tag to a digest
prompt: |
  Write `/root/lab/reg/digest-of.sh`, which takes a repository and a tag, and prints the digest the registry at `localhost:5000` has for it, such as `sha256:2604…`. It must work for single manifests and for indexes, and must not download the manifest. The checks compare it with `crane digest`.
file: /root/lab/reg/digest-of.sh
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
  mkdir -p /root/lab/reg/multi && printf 'FROM alpine:3.22\nRUN echo multi > /multi\n' > /root/lab/reg/multi/Dockerfile
  docker build -q -t localhost:5000/team/multi:1 /root/lab/reg/multi >/dev/null && docker push -q localhost:5000/team/multi:1 >/dev/null
checks:
  - name: The digest of team/api:1, a manifest
    run: '[ "$(sh /root/lab/reg/digest-of.sh team/api 1)" = "$(crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
  - name: The digest of team/multi:1, an index
    run: '[ "$(sh /root/lab/reg/digest-of.sh team/multi 1)" = "$(crane digest --insecure localhost:5000/team/multi:1)" ] && echo same'
    expect: same
setup: mkdir -p /root/lab/reg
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

```task
id: hand-push
title: Push an artifact with curl
goal: |
  Push `/root/lab/reg/note.txt` to the registry on port 5000 as **notes/readme:v1**, with curl only. The manifest is an OCI manifest with the artifactType **text/markdown**, the empty config (`application/vnd.oci.empty.v1+json`, the 2 bytes `{}`), and one layer: the file, with the media type **text/markdown** and the annotation `org.opencontainers.image.title` set to **note.txt**.
hints:
  - "Each blob: `POST /v2/notes/readme/blobs/uploads/`, then PUT the bytes to the Location with `&digest=sha256:…` and `Content-Type: application/octet-stream`."
  - "`printf '{}'` makes the empty config without a newline."
  - "Then PUT the manifest to `/v2/notes/readme/manifests/v1` with `Content-Type: application/vnd.oci.image.manifest.v1+json`."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /root/lab/reg
  printf 'Deploy with docker compose up -d.\n' > /root/lab/reg/note.txt
checks:
  - name: notes/readme:v1 is a text/markdown artifact
    run: oras manifest fetch --plain-http localhost:5000/notes/readme:v1 | jq -r '.artifactType, .config.mediaType'
    expect: |-
      text/markdown
      application/vnd.oci.empty.v1+json
  - name: Its layer is note.txt
    run: '[ "$(oras manifest fetch --plain-http localhost:5000/notes/readme:v1 | jq -r ".layers[0].digest")" = "sha256:$(sha256sum /root/lab/reg/note.txt | cut -d" " -f1)" ] && echo same'
    expect: same
  - name: oras pulls it back as note.txt
    run: rm -rf /tmp/.notes && oras pull --plain-http -o /tmp/.notes localhost:5000/notes/readme:v1 >/dev/null && cat /tmp/.notes/note.txt
    expect: Deploy with docker compose up -d.
solution: |
  cd /root/lab/reg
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

```mistakes Common mistakes
- **No Accept header.** The registry answers 404 for a manifest it has; list every type you can read.
- **Reading only the first page.** Follow the `Link` header until there is none.
- **Hashing reformatted JSON.** A digest covers the exact bytes; `jq` output hashes to something else.
- **Uploading without `Content-Type: application/octet-stream`.** curl's default form type makes the registry misread the body.
```
