---
id: oci-artifacts-and-referrers
title: OCI artifacts and referrers
summary: "A registry stores more than images. Push artifacts with oras in the spec's three shapes and read their manifests, the empty descriptor and the defaults oras fills in, and see what the Engine does with one. Attach an SBOM and a report as referrers, then follow every request: registry:3 has no referrers API, so the client keeps the list under a fallback tag, misses what other tools push, and leaves old lists behind. Compare zot's referrers API with its OCI-Subject and filter headers, see what garbage collection keeps, and copy an image with its referrers between both kinds of registry."
minutes: 40
objectives:
  - Push and pull an OCI artifact with oras, and read its manifest field by field, including the empty descriptor
  - Attach artifacts to an image, and explain how a client finds them through the referrers API or the fallback tag
  - Trace what a client must do on a registry without the API, from the OCI-Subject header to the list it keeps
  - Predict what garbage collection keeps, and copy an image with its referrers between registries
sources:
  - title: "OCI image spec: image manifest, guidelines for artifact usage"
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md#guidelines-for-artifact-usage
  - title: "OCI distribution spec: listing referrers"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#listing-referrers
  - title: "OCI distribution spec: referrers tag schema"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#referrers-tag-schema
  - title: ORAS documentation
    url: https://oras.land/docs/
resources:
  - title: oras
    url: https://github.com/oras-project/oras
    kind: tool
    note: "The command line client for OCI artifacts used in this lesson."
  - title: zot
    url: https://zotregistry.dev/
    kind: tool
    note: "An OCI-native registry with the referrers API, used here as the second registry."
  - title: "Helm: use OCI-based registries"
    url: https://helm.sh/docs/topics/registries/
    kind: docs
    note: "Helm charts pushed to and installed from any OCI registry."
  - title: Sigstore cosign
    url: https://docs.sigstore.dev/cosign/signing/signing_with_containers/
    kind: docs
    note: "Signatures and attestations stored next to images in the registry."
---
## Not just images

An image is one kind of content a registry stores: a manifest whose config is an image config and whose layers are filesystem tarballs. The same manifest format carries anything else, with other media types:

- **Helm charts**, installed with `helm install oci://…`.
- **Compose applications**, which *Publishing Compose apps to a registry* in [[compose-in-depth]] pushes with `docker compose publish`.
- **Signatures** from cosign and Notation, which *Sign and publish* in [[capstone-release-pipeline]] stores next to a release, and **SBOMs** and **scan reports** about an image.
- Policy bundles, WebAssembly modules, machine learning models.

These are **OCI artifacts**. The registry doesn't care what the bytes are. Media types tell the tools that read them what they mean.

The lab runs on node1: `registry:3` on port 5000, as in *Running a registry*, and later a second registry, zot, on port 5100. The image `lab/app:1` is `alpine:3.22` pushed from node1. The client for artifacts is **oras**:

```console runnable
$ oras version
Version:        1.3.0
Go version:     go1.26.8
OS/Arch:        linux/arm64
Git commit:     AlpineLinux
Git tree state: clean
```

## An artifact is an image manifest

The image specification allows it in so many words:

> Content other than OCI container images MAY be packaged using the image manifest. When this is done, the `config.mediaType` value MUST be set to a value specific to the artifact type or the empty value. If the `config.mediaType` is set to the empty value, the `artifactType` MUST be defined.
>
> (from the spec, *OCI image manifest*, *Guidelines for Artifact Usage*)

`oras push` uploads files as layers, each with a media type after the colon, and writes the manifest. A policy file:

```console runnable
$ printf '{"deny":["privileged","host-network"]}\n' > policy.json; oras push --plain-http localhost:5000/lab/policy:v1 --artifact-type application/vnd.lab.policy.v1+json policy.json:application/json
Preparing policy.json
Uploading 44136fa355b3 application/vnd.oci.empty.v1+json
Uploading 005e03c858ed policy.json
Uploaded  44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  005e03c858ed policy.json
Uploading 7465e2081646 application/vnd.oci.image.manifest.v1+json
Uploaded  7465e2081646 application/vnd.oci.image.manifest.v1+json
Pushed [registry] localhost:5000/lab/policy:v1
ArtifactType: application/vnd.lab.policy.v1+json
Digest: sha256:7465e20816468e6ad91491a6773937eee5f52e3a7c80f92649d8aeb9d85dc511
```

- **`Preparing policy.json`**: oras reads the file and computes its digest.
- **`Uploading`/`Uploaded 44136fa355b3 application/vnd.oci.empty.v1+json`**: the config, a blob of its own.
- **`Uploading`/`Uploaded 005e03c858ed policy.json`**: the file, as a layer. oras names a layer by its title when it has one.
- **`… application/vnd.oci.image.manifest.v1+json`**: the manifest goes last, as for any image.
- **`Pushed [registry] localhost:5000/lab/policy:v1`**: `[registry]` is the kind of target. oras can also push to an OCI layout on disk.
- **`ArtifactType`** and **`Digest`**: what the manifest declares, and the digest of the manifest itself.

The manifest:

```console runnable
$ oras manifest fetch --plain-http localhost:5000/lab/policy:v1 | jq .; echo e30= | base64 -d; echo
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.lab.policy.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/json",
      "digest": "sha256:005e03c858ed87e8dd6d548d7894e29d6fd5076fdd5883ac5c76b206e09e8c57",
      "size": 39,
      "annotations": {
        "org.opencontainers.image.title": "policy.json"
      }
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
  }
}
{}
```

- **`mediaType`**: an ordinary OCI image manifest. Nothing in the registry treats it differently.
- **`artifactType`**: what the artifact is. It must be a media type in the form RFC 6838 gives, and tools choose their own. This one is made up for the lab.
- **`config`**: the **empty descriptor**. The spec defines it for a config that has nothing to say: "The blob payload is the most minimal content that is still a valid JSON object: `{}` (`size` of 2). The blob digest of `{}` is `sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a`. The data field is optional, and if included is the base64 encoding of `{}`: `e30=`" (from the spec). The last line of the output is `e30=` decoded: `{}`.
- **`data`**: "an embedded representation of the referenced content" (from the spec, *OCI content descriptors*). A client that reads it need not fetch the blob.
- **`layers`**: one layer, `application/json` because the push said so after the colon. `size` is the file's 39 bytes. **`org.opencontainers.image.title`** is the name `oras pull` writes it to.
- **`annotations`**: oras adds the creation time.

`--descriptor` prints the manifest's own descriptor, the three fields another manifest would use to point at it:

```console runnable
$ oras manifest fetch --plain-http --descriptor localhost:5000/lab/policy:v1 | jq .
{
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "digest": "sha256:7465e20816468e6ad91491a6773937eee5f52e3a7c80f92649d8aeb9d85dc511",
  "size": 567
}
```

567 bytes. `oras pull` writes the files back, into the directory `-o` names:

```console runnable
$ oras pull --plain-http -o out localhost:5000/lab/policy:v1; ls -l out; cat out/policy.json
Downloading 7465e2081646 application/vnd.oci.image.manifest.v1+json
Processing  7465e2081646 application/vnd.oci.image.manifest.v1+json
Downloading 005e03c858ed policy.json
Downloaded  005e03c858ed policy.json
Downloaded  7465e2081646 application/vnd.oci.image.manifest.v1+json
Pulled [registry] localhost:5000/lab/policy:v1
Digest: sha256:7465e20816468e6ad91491a6773937eee5f52e3a7c80f92649d8aeb9d85dc511
total 4
-rw-r--r--    1 root     root            39 Oct  5 04:40 policy.json
{"deny":["privileged","host-network"]}
```

The manifest and the one titled layer are downloaded. No line mentions the empty config. The file is the 39 bytes that were pushed.

### Three shapes

The spec's guidelines give a decision tree for designing an artifact (from the spec):

1. "Does the artifact consist of at least one file or blob? … If no, specify the `artifactType`, and set the `config` and a single `layers` element to the empty descriptor value."
2. "Does the artifact have additional JSON formatted metadata as configuration? … If no, specify the `artifactType`, include the artifact in the `layers`, and set `config` to the empty descriptor value."
3. "For artifacts with a config blob, specify the `artifactType` to a common value for your artifact tooling, specify the `config` with the metadata for this artifact, and include the artifact in the `layers`."

`lab/policy:v1` is the second shape. Without `--artifact-type` or media types, oras fills in defaults:

```console runnable
$ printf 'a\n' > a.txt; printf 'b\n' > b.txt; oras push --plain-http localhost:5000/lab/files:v1 a.txt b.txt >/dev/null; oras manifest fetch --plain-http localhost:5000/lab/files:v1 | jq -c '.artifactType, .config.mediaType, [.layers[].mediaType]'
"application/vnd.unknown.artifact.v1"
"application/vnd.oci.empty.v1+json"
["application/vnd.oci.image.layer.v1.tar","application/vnd.oci.image.layer.v1.tar"]
```

- **`application/vnd.unknown.artifact.v1`**: the artifact type oras writes when none is given.
- **`application/vnd.oci.image.layer.v1.tar`**: the default type of a file layer. The file is uploaded as it is, not as a tar archive. The type only says what a reader should expect.

A directory is packed:

```console runnable
$ mkdir -p conf && printf 'x=1\n' > conf/app.ini; oras push --plain-http localhost:5000/lab/dir:v1 conf >/dev/null; oras manifest fetch --plain-http localhost:5000/lab/dir:v1 | jq '.layers[0] | {mediaType, annotations}'
{
  "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
  "annotations": {
    "io.deis.oras.content.digest": "sha256:62ca5c26977676806f62486006414da7f43c230b0e8c99f8cb5db70a095a1e36",
    "io.deis.oras.content.unpack": "true",
    "org.opencontainers.image.title": "conf"
  }
}
```

- **`application/vnd.oci.image.layer.v1.tar+gzip`**: oras tars and compresses the directory.
- **`io.deis.oras.content.digest`**: the digest of the uncompressed tar, which `oras pull` checks after unpacking ("the digest of the uncompressed content", from the source, `content/file/file.go` in oras-go v2.6.0).
- **`io.deis.oras.content.unpack: "true"`**: tells `oras pull` to unpack the layer into a directory named by the title.

The third shape, a config of its own, given with `--config FILE:TYPE`:

```console runnable
$ printf '{"owner":"team-a"}' > lab.json; oras push --plain-http localhost:5000/lab/cfg:v1 --config lab.json:application/vnd.lab.config.v1+json note.txt:text/plain >/dev/null; oras manifest fetch --plain-http localhost:5000/lab/cfg:v1 | jq -c '{artifactType, config: .config.mediaType, layers: [.layers[].mediaType]}'
{"artifactType":null,"config":"application/vnd.lab.config.v1+json","layers":["text/plain"]}
```

There is no `artifactType`: the config's media type, `application/vnd.lab.config.v1+json`, says what the artifact is. The spec's note covers manifests like this one: "artifacts have historically been created without an `artifactType` field, and tooling to work with artifacts should fallback to the `config.mediaType` value" (from the spec).

The first shape, no files at all, is the one `oras attach` writes when given only annotations. Further on it carries an approval:

```console runnable
$ oras attach --plain-http localhost:5100/lab/app:1 --artifact-type application/vnd.lab.approved.v1 --annotation lab.approved-by=release-team >/dev/null; D=$(oras discover --plain-http --format json --artifact-type application/vnd.lab.approved.v1 localhost:5100/lab/app:1 | jq -r '.referrers[0].digest'); oras manifest fetch --plain-http localhost:5100/lab/app@$D | jq -c '{artifactType, config: .config.mediaType, layers, annotations}'
{"artifactType":"application/vnd.lab.approved.v1","config":"application/vnd.oci.empty.v1+json","layers":[{"mediaType":"application/vnd.oci.empty.v1+json","digest":"sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a","size":2,"data":"e30="}],"annotations":{"lab.approved-by":"release-team","org.opencontainers.image.created":"2026-10-05T04:43:30Z"}}
```

The config and the single layer are both the empty descriptor. All the information is in `artifactType` and `annotations`.

```quiz
id: artifact-config
question: "What makes the manifest of `lab/policy:v1` an artifact rather than an image?"
options:
  - text: "Its artifactType, its empty config and its layer's media type, none of them an image's"
    correct: true
  - text: "It is stored in a separate area of the registry"
    why: "Artifacts use the same manifests and blobs, in the same repositories, and the registry stores them the same way."
  - text: "Its manifest has a different mediaType"
    why: "It is an ordinary application/vnd.oci.image.manifest.v1+json. The config and the artifactType carry the difference."
explain: "An artifact is an OCI image manifest whose types say it is not a container image."
```

## What Docker does with an artifact

The Engine pulls whatever a manifest points to:

```console runnable
$ docker pull localhost:5000/lab/policy:v1; echo "exit $?"; docker image ls localhost:5000/lab/policy
v1: Pulling from lab/policy
005e03c858ed: Download complete
44136fa355b3: Download complete
Digest: sha256:7465e20816468e6ad91491a6773937eee5f52e3a7c80f92649d8aeb9d85dc511
Status: Downloaded newer image for localhost:5000/lab/policy:v1
localhost:5000/lab/policy:v1
exit 0
IMAGE                          ID             DISK USAGE   CONTENT SIZE   EXTRA
localhost:5000/lab/policy:v1   7465e2081646         608B           608B
```

- Both blobs are listed with `Download complete`, and the pull succeeds with exit 0.
- **`CONTENT SIZE 608B`** is the manifest's 567 bytes, the 39-byte layer and the 2-byte config.
- **`DISK USAGE`** is no larger: there was no filesystem to unpack.

It can't run:

```console runnable
$ docker run --rm localhost:5000/lab/policy:v1; echo "exit $?"; docker rmi localhost:5000/lab/policy:v1 >/dev/null
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
exit 125
```

**`no command specified`**: the config is `{}`, with no `Entrypoint` and no `Cmd`. The error comes from the daemon, so the exit status is **125**, as *Your first docker run* in [[containers-from-zero]] showed for errors before the container starts.

## Attaching artifacts to an image

An SBOM or a scan report is about one image. A manifest says which with a **`subject`** field:

> This OPTIONAL property specifies a descriptor of another manifest. This value defines a weak association to a separate Merkle Directed Acyclic Graph (DAG) structure, and is used by the `referrers` API to include this manifest in the list of responses for the subject digest.
>
> (from the spec, *OCI image manifest*)

"Weak" means the image doesn't change. Its digest stays the same, and anything already signed or deployed by that digest stays valid. `oras attach` pushes an artifact with a subject:

```console runnable
$ cat app.txt; oras attach --plain-http localhost:5000/lab/app:1 --artifact-type application/spdx+json sbom.spdx.json
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Preparing sbom.spdx.json
Uploading 44136fa355b3 application/vnd.oci.empty.v1+json
Uploading 959c0ba84400 sbom.spdx.json
Uploaded  44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  959c0ba84400 sbom.spdx.json
Uploading 4e6a8aa06d1b application/vnd.oci.image.manifest.v1+json
Uploaded  4e6a8aa06d1b application/vnd.oci.image.manifest.v1+json
Attached to [registry] localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Digest: sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
```

- The first line is the image's digest, saved earlier in `app.txt`.
- The uploads are the same as for `oras push`: the empty config, the file and the manifest.
- **`Attached to [registry] localhost:5000/lab/app@sha256:2e1a…`**: oras resolved the tag `1` to its digest. A subject always names a digest, never a tag.

The artifact's manifest:

```console runnable
$ D=$(oras discover --plain-http --format json localhost:5000/lab/app:1 | jq -r '.referrers[] | select(.artifactType == "application/spdx+json") | .digest'); oras manifest fetch --plain-http localhost:5000/lab/app@$D | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/spdx+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar",
      "digest": "sha256:959c0ba844004e8f2bbfd413f516fd53c4aa3cc295f0b1e3add993d4cfaadc0a",
      "size": 44,
      "annotations": {
        "org.opencontainers.image.title": "sbom.spdx.json"
      }
    }
  ],
  "subject": {
    "mediaType": "application/vnd.oci.image.manifest.v1+json",
    "digest": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
    "size": 1025
  },
  "annotations": {
    "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
  }
}
```

- **`subject`**: the descriptor of `lab/app:1`, with the image manifest's 1025 bytes.
- The layer is `application/vnd.oci.image.layer.v1.tar`, because the attach gave the file no type after a colon.

A second artifact, with an annotation of its own:

```console runnable
$ docker logs registry 2>&1 | wc -l > n.txt; oras attach --plain-http localhost:5000/lab/app:1 --artifact-type application/vnd.lab.scan.v1 --annotation lab.scanner=handmade scan.txt
Preparing scan.txt
Exists    44136fa355b3 application/vnd.oci.empty.v1+json
Uploading 3f6707fcc86a scan.txt
Uploaded  3f6707fcc86a scan.txt
Uploading f6a7819403f3 application/vnd.oci.image.manifest.v1+json
Uploaded  f6a7819403f3 application/vnd.oci.image.manifest.v1+json
Attached to [registry] localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Digest: sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
```

**`Exists 44136fa355b3`**: the empty config is already in the repository, so it is not uploaded again.

Artifacts whose subject is an image are its **referrers**. `oras discover` lists them as a tree:

```console runnable
$ oras discover --plain-http localhost:5000/lab/app:1
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
├── application/spdx+json
│   └── sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
│       └── [annotations]
│           └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
└── application/vnd.lab.scan.v1
    └── sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
        └── [annotations]
            ├── lab.scanner: handmade
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
```

- The root is the image, by digest.
- Under it, each referrer's `artifactType`, then its digest, then its annotations: `lab.scanner` from `--annotation`, and the creation time oras adds.

The same as JSON:

```console runnable
$ oras discover --plain-http --format json localhost:5000/lab/app:1 | jq .
{
  "reference": "localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "digest": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
  "size": 1025,
  "referrers": [
    {
      "reference": "localhost:5000/lab/app@sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e",
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e",
      "size": 743,
      "annotations": {
        "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
      },
      "artifactType": "application/spdx+json",
      "referrers": []
    },
    {
      "reference": "localhost:5000/lab/app@sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c",
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c",
      "size": 768,
      "annotations": {
        "lab.scanner": "handmade",
        "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
      },
      "artifactType": "application/vnd.lab.scan.v1",
      "referrers": []
    }
  ]
}
```

Each referrer is a descriptor with `artifactType` and `annotations` copied from its manifest, and its own `referrers`, empty here. `--artifact-type` keeps one type:

```console runnable
$ oras discover --plain-http --artifact-type application/vnd.lab.scan.v1 localhost:5000/lab/app:1
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/vnd.lab.scan.v1
    └── sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
        └── [annotations]
            ├── lab.scanner: handmade
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
```

## Finding referrers: the API and the fallback tag

A subject points from the artifact to the image. To go the other way, from an image to what refers to it, the distribution specification has two mechanisms:

```diagram referrers-graph
Referrers point to their subject by digest. Clients find them through the referrers API, or, where the registry has none, through a tag named after the subject's digest.
```

- **The referrers API**: `GET /v2/<name>/referrers/<digest>`, with an optional `?artifactType=` filter. The registry keeps the list.
- **The referrers tag schema**, for registries without the API: the client keeps the list as an image index under a tag made from the subject's digest, `<alg>-<ref>`. "a manifest with the `subject` field digest set to `sha256:aaaa…` in the `registry.example.org/project` repository would have a descriptor in the referrers list at `registry.example.org/project:sha256-aaaa…`" (from the spec).

`registry:3` has no referrers API:

```console runnable
$ curl -s -w ' %{http_code}\n' localhost:5000/v2/lab/app/referrers/$(cat app.txt); oras discover --plain-http --distribution-spec v1.1-referrers-api localhost:5000/lab/app:1; curl -s localhost:5000/v2/lab/app/tags/list
404 page not found
 404
Error: failed to query referrers API: unsupported
{"name":"lab/app","tags":["1","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"]}
```

- **`404 page not found`**, in plain text, is the router's answer to a path it has no route for. Distribution v3.1.2 registers seven routes: `base`, `manifest`, `tags`, `blob`, `blob-upload`, `blob-upload-chunk` and `catalog` (from the source, `registry/api/v2/routes.go`). A registry with the API must not answer 404: "If the registry supports the referrers API, the registry MUST NOT return a `404 Not Found` to a referrers API requests" (from the spec).
- **`--distribution-spec v1.1-referrers-api`** forbids oras to fall back, and it fails with **`unsupported`**.
- **The tag list has a second tag**, `sha256-2e1a…`: the fallback tag oras wrote.

What the tag holds:

```console runnable
$ A=$(cat app.txt); curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/lab/app/manifests/sha256-${A#sha256:} | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e",
      "size": 743,
      "annotations": {
        "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
      },
      "artifactType": "application/spdx+json"
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c",
      "size": 768,
      "annotations": {
        "lab.scanner": "handmade",
        "org.opencontainers.image.created": "2026-10-05T04:40:52Z"
      },
      "artifactType": "application/vnd.lab.scan.v1"
    }
  ]
}
```

An image index whose `manifests` are the two referrers, each with its `artifactType` and the annotations of its manifest. It is the response the API would give: "This tag should return an image index matching the expected response of the referrers API" (from the spec).

### What oras sent

The access log of the second `oras attach`, one request per line as status, method and path:

```console runnable
$ docker logs registry 2>&1 | tail -n +$(($(cat n.txt) + 1)) | grep -E '^[0-9.]+ - - ' | sed -E 's/^.*\] "([A-Z]+) ([^ ]+) HTTP[^"]*" ([0-9]+).*/\3 \1 \2/'
200 HEAD /v2/lab/app/manifests/1
404 HEAD /v2/lab/app/manifests/sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
200 HEAD /v2/lab/app/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
404 HEAD /v2/lab/app/blobs/sha256:3f6707fcc86a918fd337c4baee37236f8e83737f8c1f2bc3a0c891835d96ec88
202 POST /v2/lab/app/blobs/uploads/
201 PUT /v2/lab/app/blobs/uploads/01a10a5d-5aa8-7074-b7b0-f0d25770673e?_state=Zaa6bQuBqZqq5_mWh-X7OiPlrmnwo-JL2hiDy7qHRNZ7Ik5hbWUiOiJsYWIvYXBwIiwiVVVJRCI6IjAxYTEwYTVkLTVhYTgtNzA3NC1iN2IwLWYwZDI1NzcwNjczZSIsIk9mZnNldCI6MCwiU3RhcnRlZEF0IjoiMjAyNi0xMC0wNVQwNDo0MDo1Mi42NDgwMjk5NzJaIn0%3D&digest=sha256%3A3f6707fcc86a918fd337c4baee37236f8e83737f8c1f2bc3a0c891835d96ec88
201 PUT /v2/lab/app/manifests/sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
200 GET /v2/lab/app/manifests/sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
201 PUT /v2/lab/app/manifests/sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

1. **`HEAD …/manifests/1`**: resolve the tag to the image's digest.
2. **`HEAD …/manifests/sha256:f6a7…`**: is the artifact already there? `404`.
3. **`HEAD` on the two blobs**: the empty config exists (`200`), the report doesn't (`404`).
4. **`POST`** and **`PUT`**: the report's upload, in one `PUT`, as *The registry HTTP API* showed.
5. **`PUT …/manifests/sha256:f6a7…`**: the artifact's manifest, by digest. `201`.
6. **`GET …/manifests/sha256-2e1a…`**: the current list, from the fallback tag.
7. **`PUT …/manifests/sha256-2e1a…`**: the list with the new referrer added.

There is no request to `/referrers/`. oras learned the registry has no API from the response to step 5, following the spec:

> When processing a request for an image manifest with the `subject` field, a registry implementation that supports the referrers API MUST respond with the response header `OCI-Subject: <subject digest>` to indicate to the client that the registry processed the request's `subject`.
>
> When pushing a manifest with the `subject` field and the `OCI-Subject` header was not set, the client MUST:
>
> 1. Pull the current referrers list using the referrers tag schema.
> 2. If that pull returns a manifest other than the expected image index, the client SHOULD report a failure and skip the remaining steps.
> 3. If the tag returns a 404, the client MUST begin with an empty image index.
> 4. Verify the descriptor for the manifest is not already in the referrers list (duplicate entries SHOULD NOT be created).
> 5. Append a descriptor for the pushed manifest to the manifests in the referrers list. The value of the `artifactType` MUST be set to the `artifactType` value in the pushed manifest, if present. If the `artifactType` is empty or missing in a pushed image manifest, the value of `artifactType` MUST be set to the config descriptor `mediaType` value. All annotations from the pushed manifest MUST be copied to this descriptor.
> 6. Push the updated referrers list using the same referrers tag schema.
>
> (from the spec, *Pushing Manifests with Subject*)

oras-go reads the header after every manifest push (from the source, `registry/remote/repository.go` in oras-go v2.6.0):

```go
func (s *manifestStore) checkOCISubjectHeader(resp *http.Response) {
	// If the "OCI-Subject" header is set, it indicates that the registry
	// supports the Referrers API and has processed the subject of the manifest.
	if subjectHeader := resp.Header.Get(headerOCISubject); subjectHeader != "" {
		s.repo.SetReferrersCapability(true)
	}

	// If the "OCI-Subject" header is NOT set, it means that either the manifest
	// has no subject OR the referrers API is NOT supported by the registry.
	//
	// Since we don't know whether the pushed manifest has a subject or not,
	// we do not set the referrers capability to false at here.
}
```

and when a manifest with a subject was pushed and no header came back, it switches to the tag:

```go
	// if the manifest has a subject but the remote registry does not process it,
	// it means that the Referrers API is not supported by the registry.
	s.repo.SetReferrersCapability(false)
	return s.updateReferrersIndex(ctx, subject, referrerChange{desc, referrerOperationAdd})
}
```

The tag's name is built the way the spec says (from the source, `registry/remote/referrers.go`):

```go
func buildReferrersTag(desc ocispec.Descriptor) (string, error) {
	if err := desc.Digest.Validate(); err != nil {
		return "", fmt.Errorf("failed to build referrers tag for %s: %w", desc.Digest, err)
	}
	alg := desc.Digest.Algorithm().String()
	encoded := desc.Digest.Encoded()
	return alg + "-" + encoded, nil
}
```

### The old lists stay

The spec doesn't say what becomes of the index the tag pointed to before. oras-go deletes it unless told to skip it, and the oras CLI tells it to skip it (from the source, `cmd/oras/internal/option/remote.go` in oras v1.3.0):

```go
	repo.SkipReferrersGC = true
```

So every attach leaves the previous list behind as an untagged index. The manifests stored in `lab/app` after two attaches, each with its media type, its `artifactType` and, for an index, the types it lists, then where the fallback tag points:

```console runnable
$ docker exec registry sh -c 'ls /var/lib/registry/docker/registry/v2/repositories/lab/app/_manifests/revisions/sha256' > revs.txt; for d in $(cat revs.txt); do printf '%s ' ${d:0:12}; curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/lab/app/manifests/sha256:$d | jq -r -c '[.mediaType, .artifactType // "-", ([.manifests[]?.artifactType] | join(","))] | join(" ")'; done; A=$(cat app.txt); crane digest --insecure localhost:5000/lab/app:sha256-${A#sha256:}
2e1a7aa4cbc4 application/vnd.oci.image.manifest.v1+json -
4440d7c6bbd6 application/vnd.oci.image.index.v1+json - application/spdx+json
7c80621c6757 application/vnd.oci.image.manifest.v1+json application/vnd.lab.scan.v1
a23ac32ce0d9 application/vnd.oci.image.manifest.v1+json application/spdx+json
bad13a21149e application/vnd.oci.image.index.v1+json - application/spdx+json,application/vnd.lab.scan.v1
sha256:bad13a21149ee602fb52c90747f8366c964391e411f674bae2bf4290ab10cfab
```

- **`2e1a7aa4cbc4`**: the image.
- **`a23ac32ce0d9`** and **`7c80621c6757`**: the SBOM and the report.
- **`4440d7c6bbd6`**: the list after the first attach, with the SBOM only. No tag points to it.
- **`bad13a21149e`**: the list after the second attach, with both. The fallback tag points to it.

### Fallback tags in tag lists

To a registry without the API, a fallback tag is a tag like any other, and scripts that list tags see it. `oras repo tags` can skip them:

```console runnable
$ oras repo tags --plain-http localhost:5000/lab/app; oras repo tags --plain-http --exclude-digest-tags localhost:5000/lab/app
1
sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
1
```

`--exclude-digest-tags` drops tags that look like `<alg>-<hex>`. A cleanup script that deletes "old" tags must do the same, or it deletes the lists.

```quiz
id: fallback-tag
question: "A script that deletes old tags from registry:3 also deletes `sha256-2e1a…`. What breaks?"
options:
  - text: "Clients can no longer find the SBOM and report attached to that image, although they are still stored"
    correct: true
  - text: "The image sha256:2e1a… itself is deleted"
    why: "The fallback tag points to an index of referrers, not to the image."
  - text: "Nothing: oras uses the referrers API instead"
    why: "registry:3 has no referrers API. The tag is the only way to find them."
explain: "On registries without the API, the fallback tag is the list of referrers. Deleting it loses the list; the referrers themselves remain until garbage collection."
```

## The client keeps the list

On a registry without the API, the list is only as good as the clients that update it. The spec says so: "Maintaining the content of this tag is the responsibility of clients pushing and deleting image manifests that contain a `subject` field." It warns about races too: "multiple clients could attempt to update the tag simultaneously resulting in race conditions and data loss" (from the spec).

A referrer pushed by hand with `curl`, which knows nothing of fallback tags: a note, `text/plain`, with `lab/app:1` as its subject:

```console runnable
$ for f in note.txt empty.json; do loc=$(curl -si -X POST localhost:5000/v2/lab/app/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); curl -s -o /dev/null -X PUT -H 'Content-Type: application/octet-stream' --data-binary @$f "$loc&digest=sha256:$(sha256sum $f | cut -d' ' -f1)"; done; A=$(cat app.txt); jq -n -c --arg a $A --arg n sha256:$(sha256sum note.txt | cut -d' ' -f1) '{schemaVersion: 2, mediaType: "application/vnd.oci.image.manifest.v1+json", artifactType: "text/plain", config: {mediaType: "application/vnd.oci.empty.v1+json", digest: "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a", size: 2}, layers: [{mediaType: "text/plain", digest: $n, size: 34}], subject: {mediaType: "application/vnd.oci.image.manifest.v1+json", digest: $a, size: 1025}}' > ref.json; curl -si -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @ref.json localhost:5000/v2/lab/app/manifests/sha256:$(sha256sum ref.json | cut -d' ' -f1) | tr -d '\r' | grep -i -e '^HTTP' -e '^oci-' -e '^docker-content-digest'; oras discover --plain-http localhost:5000/lab/app:1
HTTP/1.1 201 Created
Docker-Content-Digest: sha256:f2efaf9617acfa51b0e62e2ce3a7a55aeef3140f6321d5791fb90e59d856e3d9
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
├── application/spdx+json
│   └── sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
│       └── [annotations]
│           └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
└── application/vnd.lab.scan.v1
    └── sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
        └── [annotations]
            ├── lab.scanner: handmade
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
```

- **`201 Created`**, and no `OCI-Subject` header in the response.
- `oras discover` still lists two referrers. The note is stored, but no list names it, so nothing finds it.

A subject that doesn't exist is accepted too:

```console runnable
$ jq -c '.subject.digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"' ref.json > ghost.json; curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @ghost.json localhost:5000/v2/lab/app/manifests/ghost
201
```

The spec requires it, so that an image and its referrers can be pushed in either order: "A registry MUST initially accept an otherwise valid manifest with a `subject` field that references a manifest that does not exist in the repository, allowing clients to push a manifest and referrers to that manifest in either order" (from the spec).

Deleting a referrer also has to update the list. The spec's steps for a registry without the API (from the spec, *Deleting Manifests*):

> 1. Pull the referrers list using the referrers tag schema.
> 2. Remove the descriptor entry from the array of manifests that references the deleted manifest.
> 3. Push the updated referrers list using the same referrers tag schema.

`oras manifest delete` of the report, on the registry of the previous listing, with the access log:

```console runnable
$ docker logs registry 2>&1 | wc -l > n.txt; S=$(oras discover --plain-http --format json localhost:5000/lab/app:1 | jq -r '.referrers[] | select(.artifactType == "application/vnd.lab.scan.v1") | .digest'); oras manifest delete --plain-http --force localhost:5000/lab/app@$S; docker logs registry 2>&1 | tail -n +$(($(cat n.txt) + 1)) | grep -E '^[0-9.]+ - - ' | sed -E 's/^.*\] "([A-Z]+) ([^ ]+) HTTP[^"]*" ([0-9]+).*/\3 \1 \2/'
Deleted [registry] localhost:5000/lab/app@sha256:7c80621c6757dda47035307df4153a00af729b1b5a70ec4685003f8641ae831a
200 HEAD /v2/lab/app/manifests/1
404 GET /v2/lab/app/referrers/sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
200 GET /v2/lab/app/manifests/sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
404 GET /v2/lab/app/manifests/sha256-a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
404 GET /v2/lab/app/manifests/sha256-7c80621c6757dda47035307df4153a00af729b1b5a70ec4685003f8641ae831a
200 HEAD /v2/lab/app/manifests/sha256:7c80621c6757dda47035307df4153a00af729b1b5a70ec4685003f8641ae831a
200 GET /v2/lab/app/manifests/sha256:7c80621c6757dda47035307df4153a00af729b1b5a70ec4685003f8641ae831a
404 GET /v2/lab/app/referrers/sha256:0000000000000000000000000000000000000000000000000000000000000000
200 GET /v2/lab/app/manifests/sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
201 PUT /v2/lab/app/manifests/sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
202 DELETE /v2/lab/app/manifests/sha256:7c80621c6757dda47035307df4153a00af729b1b5a70ec4685003f8641ae831a
```

- The first five requests come from the `oras discover` that finds the report's digest. It tries the API (`404`), falls back to the tag, and then looks for referrers of each referrer, under their own fallback tags, which don't exist.
- **`HEAD`** and **`GET …/manifests/sha256:7c80…`**: `oras manifest delete` reads the manifest it is about to delete, to find its subject.
- **`GET …/referrers/sha256:0000…`**: a new process doesn't know whether the API exists, so oras asks once, with a digest of zeros.
- **`GET`** and **`PUT …/manifests/sha256-2e1a…`**: the list, without the report.
- **`DELETE`**: only then the manifest.

The zero digest and what oras makes of the answer (from the source, `registry/remote/repository.go`):

```go
	ref := r.Reference
	ref.Reference = zeroDigest
	ctx = auth.AppendRepositoryScope(ctx, ref, auth.ActionPull)

	url := buildReferrersURL(r.PlainHTTP, ref, "")
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return false, err
	}
	resp, err := r.do(req)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()

	switch resp.StatusCode {
	case http.StatusOK:
		supported := resp.Header.Get("Content-Type") == ocispec.MediaTypeImageIndex
		r.SetReferrersCapability(supported)
		return supported, nil
	case http.StatusNotFound:
		if err := errutil.ParseErrorResponse(resp); errutil.IsErrorCode(err, errcode.ErrorCodeNameUnknown) {
			// repository not found
			return false, err
		}
		r.SetReferrersCapability(false)
		return false, nil
	default:
		return false, errutil.ParseErrorResponse(resp)
	}
}
```

`200` with an index content type means the API exists. A `404` that isn't `NAME_UNKNOWN` means it doesn't.

On the first registry, `oras manifest delete` of the report gives:

```console runnable
$ S=$(oras discover --plain-http --format json localhost:5000/lab/app:1 | jq -r '.referrers[] | select(.artifactType == "application/vnd.lab.scan.v1") | .digest'); oras manifest delete --plain-http --force localhost:5000/lab/app@$S; oras discover --plain-http localhost:5000/lab/app:1
Deleted [registry] localhost:5000/lab/app@sha256:f6a7819403f3d62ce9f7c6fbbd7277db66b0ad6ddf4b86af0d6a55c04d033e7c
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
        └── [annotations]
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
```

Then the image itself, deleted by digest through the API:

```console runnable
$ A=$(cat app.txt); curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:5000/v2/lab/app/manifests/$A; curl -s localhost:5000/v2/lab/app/tags/list; oras discover --plain-http localhost:5000/lab/app@$A
202
{"name":"lab/app","tags":["ghost","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"]}
Error response from registry: localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f: not found
```

- **`202`**: the image's manifest is deleted, and its tag `1` with it.
- The fallback tag `sha256-2e1a…` is still in the list, and so is `ghost`, the manifest with the made-up subject.
- **`not found`**: oras can't resolve the image any more.

The spec leaves the fallback tag to the client: "When deleting a manifest that has an associated referrers tag schema, clients MAY also delete the referrers tag when it returns a valid image index" (from the spec). Here nothing deleted it, so the list is waiting for the digest to come back. Push the same image again:

```console runnable
$ docker tag alpine:3.22 localhost:5000/lab/app:1; docker push -q localhost:5000/lab/app:1; docker rmi localhost:5000/lab/app:1 >/dev/null; oras discover --plain-http localhost:5000/lab/app:1
localhost:5000/lab/app:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 -> sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
        └── [annotations]
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
```

- **`Info -> Not all multiplatform-content is present…`**: node1 has only the arm64 image of `alpine:3.22`, so Docker pushes that platform's manifest, `2e1a…`, as it did the first time.
- The same digest, so the SBOM is attached again.

## A registry with the referrers API

zot implements the referrers API. Its image `zot-minimal`, without zot's extensions, runs on port 5100:

```console runnable
$ docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' zot; docker cp zot:/etc/zot/config.json - | tar -xO; echo
["/usr/local/bin/zot-linux-arm64-minimal"] ["serve","/etc/zot/config.json"]
{
  "storage":{
      "rootDirectory":"/var/lib/registry"
  },
  "http":{
      "address":"0.0.0.0",
      "port":"5000"
  },
  "log":{
      "level":"debug"
  }
}
```

- The entrypoint is the zot binary, with `serve` and the configuration file as the command.
- **`storage.rootDirectory`**: the same path `registry:3` uses, `/var/lib/registry`.
- **`http.address`** and **`http.port`**: inside the container, port 5000.
- **`log.level: debug`**: every request is logged, as JSON.

`lab/app:1` pushed to zot, then the SBOM attached, with zot's log of the requests:

```console runnable
$ docker logs zot 2>&1 | wc -l > n.txt; oras attach --plain-http localhost:5100/lab/app:1 --artifact-type application/spdx+json sbom.spdx.json; docker logs zot 2>&1 | tail -n +$(($(cat n.txt) + 1)) | jq -r 'select(.method) | "\(.statusCode) \(.method) \(.path)"'
Preparing sbom.spdx.json
Uploading 44136fa355b3 application/vnd.oci.empty.v1+json
Uploading 959c0ba84400 sbom.spdx.json
Uploaded  44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  959c0ba84400 sbom.spdx.json
Uploading a23ac32ce0d9 application/vnd.oci.image.manifest.v1+json
Uploaded  a23ac32ce0d9 application/vnd.oci.image.manifest.v1+json
Attached to [registry] localhost:5100/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
Digest: sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
200 HEAD /v2/lab/app/manifests/1
404 HEAD /v2/lab/app/manifests/sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
404 HEAD /v2/lab/app/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
404 HEAD /v2/lab/app/blobs/sha256:959c0ba844004e8f2bbfd413f516fd53c4aa3cc295f0b1e3add993d4cfaadc0a
202 POST /v2/lab/app/blobs/uploads/
202 POST /v2/lab/app/blobs/uploads/
201 PUT /v2/lab/app/blobs/uploads/d15105b7-8398-4ef8-a6e9-596727c6adab?digest=sha256%3A44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
201 PUT /v2/lab/app/blobs/uploads/720f3788-930e-4fdc-8c97-d3a64d79df50?digest=sha256%3A959c0ba844004e8f2bbfd413f516fd53c4aa3cc295f0b1e3add993d4cfaadc0a
201 PUT /v2/lab/app/manifests/sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
```

The blobs and the manifest, and nothing else: no `GET` or `PUT` of a fallback tag. After the report is attached too, the API:

```console runnable
$ oras attach --plain-http localhost:5100/lab/app:1 --artifact-type application/vnd.lab.scan.v1 --annotation lab.scanner=handmade scan.txt >/dev/null; curl -s -i localhost:5100/v2/lab/app/referrers/$(cat app.txt) | tr -d '\r' | sed -n '1,/^$/p' | grep -i -e '^HTTP' -e '^content-type' -e '^oci-'; curl -s localhost:5100/v2/lab/app/referrers/$(cat app.txt) | jq .
HTTP/1.1 200 OK
Content-Type: application/vnd.oci.image.index.v1+json
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9",
      "size": 743,
      "annotations": {
        "org.opencontainers.image.created": "2026-10-05T04:43:30Z"
      },
      "artifactType": "application/spdx+json"
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:491b7ffd7ef58eae18b68e21c55effd11334be935bc5616a9169898210169922",
      "size": 768,
      "annotations": {
        "lab.scanner": "handmade",
        "org.opencontainers.image.created": "2026-10-05T04:43:30Z"
      },
      "artifactType": "application/vnd.lab.scan.v1"
    }
  ]
}
```

- **`200 OK`** and **`Content-Type: application/vnd.oci.image.index.v1+json`**, as the spec requires.
- The same index the fallback tag held on `registry:3`, built by the registry from the manifests that name the subject.

Filtered by type:

```console runnable
$ curl -s -i 'localhost:5100/v2/lab/app/referrers/'$(cat app.txt)'?artifactType=application/vnd.lab.scan.v1' | tr -d '\r' | grep -i -e '^HTTP' -e '^oci-' -e '"artifactType'
HTTP/1.1 200 OK
Oci-Filters-Applied: artifactType
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:491b7ffd7ef58eae18b68e21c55effd11334be935bc5616a9169898210169922","size":768,"annotations":{"lab.scanner":"handmade","org.opencontainers.image.created":"2026-10-05T04:43:30Z"},"artifactType":"application/vnd.lab.scan.v1"}]}
```

**`Oci-Filters-Applied: artifactType`**: "If filtering is requested and applied, the response MUST include a header `OCI-Filters-Applied: artifactType` denoting that an `artifactType` filter was applied" (from the spec). HTTP header names are case-insensitive, so zot's `Oci-Filters-Applied` is the same header. A client that gets no such header must filter the list itself.

A digest with no referrers, an invalid digest, and the tags:

```console runnable
$ curl -s -w ' %{http_code}\n' localhost:5100/v2/lab/app/referrers/sha256:1111111111111111111111111111111111111111111111111111111111111111; curl -s -w ' %{http_code}\n' localhost:5100/v2/lab/app/referrers/sha256:bad; curl -s localhost:5100/v2/lab/app/tags/list; echo
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[]} 200
 400
{"name":"lab/app","tags":["1"]}
```

- **`"manifests":[]`** with **`200`**: "If a query results in no matching referrers, an empty manifest list MUST be returned" (from the spec).
- **`400`** for `sha256:bad`: "If the request is invalid, such as a `<digest>` with an invalid syntax, a `400 Bad Request` MUST be returned" (from the spec).
- **`"tags":["1"]`**: no fallback tag.

The hand-made note pushed with `curl`, as on `registry:3`:

```console runnable
$ printf 'Deploy with docker compose up -d.\n' > note.txt; for f in note.txt; do loc=$(curl -si -X POST localhost:5100/v2/lab/app/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); case $loc in http*) ;; *) loc=http://localhost:5100$loc;; esac; curl -s -o /dev/null -X PUT -H 'Content-Type: application/octet-stream' --data-binary @$f "$loc?digest=sha256:$(sha256sum $f | cut -d' ' -f1)"; done; printf '{}' > empty.json; loc=$(curl -si -X POST localhost:5100/v2/lab/app/blobs/uploads/ | tr -d '\r' | awk 'tolower($1) == "location:" {print $2}'); case $loc in http*) ;; *) loc=http://localhost:5100$loc;; esac; curl -s -o /dev/null -X PUT -H 'Content-Type: application/octet-stream' --data-binary @empty.json "$loc?digest=sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"; A=$(cat app.txt); jq -n -c --arg a $A --arg n sha256:$(sha256sum note.txt | cut -d' ' -f1) '{schemaVersion: 2, mediaType: "application/vnd.oci.image.manifest.v1+json", artifactType: "text/plain", config: {mediaType: "application/vnd.oci.empty.v1+json", digest: "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a", size: 2}, layers: [{mediaType: "text/plain", digest: $n, size: 34}], subject: {mediaType: "application/vnd.oci.image.manifest.v1+json", digest: $a, size: 1025}}' > ref.json; curl -si -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @ref.json localhost:5100/v2/lab/app/manifests/sha256:$(sha256sum ref.json | cut -d' ' -f1) | tr -d '\r' | grep -i -e '^HTTP' -e '^oci-' -e '^docker-content-digest'; oras discover --plain-http localhost:5100/lab/app:1
HTTP/1.1 201 Created
Docker-Content-Digest: sha256:f2efaf9617acfa51b0e62e2ce3a7a55aeef3140f6321d5791fb90e59d856e3d9
Oci-Subject: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5100/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
├── application/spdx+json
│   └── sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
│       └── [annotations]
│           └── org.opencontainers.image.created: "2026-10-05T04:43:30Z"
├── application/vnd.lab.scan.v1
│   └── sha256:491b7ffd7ef58eae18b68e21c55effd11334be935bc5616a9169898210169922
│       └── [annotations]
│           ├── lab.scanner: handmade
│           └── org.opencontainers.image.created: "2026-10-05T04:43:30Z"
└── text/plain
    └── sha256:f2efaf9617acfa51b0e62e2ce3a7a55aeef3140f6321d5791fb90e59d856e3d9
```

- **`Oci-Subject: sha256:2e1a…`**: zot processed the subject.
- `oras discover` lists the note. With the API, the registry indexes every manifest with a subject, whichever client pushed it.

A made-up subject:

```console runnable
$ jq -c '.subject.digest = "sha256:1111111111111111111111111111111111111111111111111111111111111111"' ref.json > ghost.json; curl -si -X PUT -H 'Content-Type: application/vnd.oci.image.manifest.v1+json' --data-binary @ghost.json localhost:5100/v2/lab/app/manifests/ghost | tr -d '\r' | grep -i -e '^HTTP' -e '^oci-'; curl -s localhost:5100/v2/lab/app/referrers/sha256:1111111111111111111111111111111111111111111111111111111111111111 | jq -c '[.manifests[].artifactType]'
HTTP/1.1 201 Created
Oci-Subject: sha256:1111111111111111111111111111111111111111111111111111111111111111
["text/plain"]
```

Accepted with `Oci-Subject`, and listed under the digest that doesn't exist.

`--distribution-spec v1.1-referrers-tag` makes oras use the tag schema even here:

```console runnable
$ oras attach --plain-http --distribution-spec v1.1-referrers-tag localhost:5100/lab/app:1 --artifact-type application/vnd.lab.tagged.v1 scan.txt >/dev/null; curl -s localhost:5100/v2/lab/app/tags/list; echo
{"name":"lab/app","tags":["1","ghost","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"]}
```

The fallback tag appears in zot's tag list, next to `ghost`. Use it only for clients that read fallback tags and not the API.

A registry that adds the API later must still list what clients pushed with tags: "Registries MUST include preexisting image manifests that are listed in an image index tagged with the referrers tag schema and have a valid `subject` field in the referrers API response" (from the spec, *Enabling the Referrers API*).

```quiz
id: subject-header
question: "oras pushes a manifest with a subject and the response has no OCI-Subject header. What does it do next?"
options:
  - text: "GETs the fallback tag, adds the new descriptor, and PUTs the tag back"
    correct: true
  - text: "Retries the push until the header appears"
    why: "A missing header means the registry has no referrers API. Retrying changes nothing."
  - text: "Nothing: the registry indexes the referrer anyway"
    why: "That is what OCI-Subject would say. Without it the client must keep the list, as the access log shows."
explain: "OCI-Subject tells the client that the registry processed the subject. Without it, the client must keep the list itself, under the fallback tag."
```

## Referrers of referrers

A signature can refer to an SBOM, which refers to the image. Attaching to the SBOM's digest:

```console runnable
$ oras attach --plain-http localhost:5000/lab/app:1 --artifact-type application/spdx+json sbom.spdx.json | tail -1 | tee sbom.txt; S=$(cut -d' ' -f2 sbom.txt); oras attach --plain-http localhost:5000/lab/app@$S --artifact-type application/vnd.lab.signature.v1 sig.txt | tail -1; oras discover --plain-http localhost:5000/lab/app:1
Digest: sha256:b20f1831198bbdcfd6be2f0950dd0dbcb197f50fdf8b87e6a5095f3b7f379c4c
Digest: sha256:fb42a875a58665c68fda5ed04dac0d983b82432c9991c824dda36e74d627db89
localhost:5000/lab/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:b20f1831198bbdcfd6be2f0950dd0dbcb197f50fdf8b87e6a5095f3b7f379c4c
        ├── [annotations]
        │   └── org.opencontainers.image.created: "2026-10-05T04:44:41Z"
        └── application/vnd.lab.signature.v1
            └── sha256:fb42a875a58665c68fda5ed04dac0d983b82432c9991c824dda36e74d627db89
                └── [annotations]
                    └── org.opencontainers.image.created: "2026-10-05T04:44:41Z"
```

The tree has a level per subject. On `registry:3` each subject has its own fallback tag:

```console runnable
$ oras attach --plain-http localhost:5000/lab/app:1 --artifact-type application/vnd.lab.scan.v1 scan.txt >/dev/null; curl -s localhost:5000/v2/lab/app/tags/list; echo
{"name":"lab/app","tags":["1","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f","sha256-b20f1831198bbdcfd6be2f0950dd0dbcb197f50fdf8b87e6a5095f3b7f379c4c"]}
```

`sha256-2e1a…` lists the SBOM and the report, and `sha256-b20f…` lists the signature on the SBOM.

## Referrers and garbage collection

Garbage collection with `--delete-untagged`, as in *Deleting images and reclaiming space*, deletes every manifest no tag points to, unless a tagged manifest lists it. Referrers are untagged. A dry run on this registry, with the registry stopped, hiding the `marking blob` lines of `lab/app`:

```console runnable
$ docker stop registry >/dev/null; docker run --rm -v artdata:/var/lib/registry registry:3 garbage-collect --delete-untagged --dry-run /etc/distribution/config.yml 2>/dev/null | grep -v '^lab/app: marking blob'
lab/app
lab/app: marking manifest sha256:0f3958dca0a63de5f7ddc06c05ae0ce52660b4edf87908db4b58cf2f91ff122c
lab/app: marking manifest sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
lab/app: marking manifest sha256:4c86895466b25cf496c2be2709c9858399ecd32aafde6e0091cd6863c5fc043c
lab/cfg
lab/cfg: marking manifest sha256:b5a55113cf1d9f86863e2004490cc0fb2715439b5dd9a2b9611c1b1f0e2f2733
lab/cfg: marking blob sha256:0593a5e1643260a58519dd21446dd336387f5fc7dfb4c4569d98b5299ac13e97
lab/cfg: marking blob sha256:3d520abfde3990f8a5e13d2ecccb5d0fb642d4e1b71a12d4f7da47f05d2ae3ad
manifest eligible for deletion: {lab/app sha256:cd020542c6f74e98fee90fa2cad8651f58b185fda7909654071bd0ceb61a7769 [1 sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f sha256-b20f1831198bbdcfd6be2f0950dd0dbcb197f50fdf8b87e6a5095f3b7f379c4c]}

15 blobs marked, 1 blobs and 1 manifests eligible for deletion
blob eligible for deletion: sha256:cd020542c6f74e98fee90fa2cad8651f58b185fda7909654071bd0ceb61a7769
```

- **Three manifests are marked**: the image, under tag `1`, and the two fallback indexes, under `sha256-2e1a…` and `sha256-b20f…`.
- **The SBOM, the report and the signature are not in this list.** Each is marked as a child of a tagged index, on one of the `marking blob` lines the `grep` hides.
- **One manifest is eligible for deletion**: `cd020542…`, the list the first attach wrote, which no tag points to any more. The tags in brackets are every tag of the repository, which the sweep checks for references to it, not tags of that manifest.

The source (from the source, `registry/storage/garbagecollect.go` in Distribution v3.1.2):

```go
		err = manifestEnumerator.Enumerate(ctx, func(dgst digest.Digest) error {
			if opts.RemoveUntagged {
				// fetch all tags where this manifest is the latest one
				tags, err := repository.Tags(ctx).Lookup(ctx, v1.Descriptor{Digest: dgst})
				if err != nil {
					return fmt.Errorf("failed to retrieve tags for digest %v: %v", dgst, err)
				}
				if len(tags) == 0 {
					// fetch all tags from repository
					// all of these tags could contain manifest in history
					// which means that we need check (and delete) those references when deleting manifest
					allTags, err := repository.Tags(ctx).All(ctx)
					if err != nil {
						if _, ok := err.(distribution.ErrRepositoryUnknown); ok {
							if !opts.Quiet {
								emit("manifest tags path of repository %s does not exist", repoName)
							}
							return nil
						}
						return fmt.Errorf("failed to retrieve tags %v", err)
					}
					manifestArr = append(manifestArr, ManifestDel{Name: repoName, Digest: dgst, Tags: allTags})
					return nil
				}
```

The marking follows only what `References()` returns, and for an image manifest that is the config and the layers (from the source, `manifest/ocischema/manifest.go`):

```go
func (m Manifest) References() []v1.Descriptor {
	references := make([]v1.Descriptor, 0, 1+len(m.Layers))
	references = append(references, m.Config)
	references = append(references, m.Layers...)
	return references
}
```

The `subject` is not followed in either direction. An image doesn't keep its referrers, and a referrer doesn't keep its image. On `registry:3`, the referrers survive `--delete-untagged` only because a tagged fallback index lists them. Delete that tag, or a referrer a client forgot to list, and the next collection with `--delete-untagged` removes them.

```quiz
id: gc-referrers
question: "On registry:3, the hand-pushed note from earlier is stored but in no list. What does garbage-collect --delete-untagged do with it?"
options:
  - text: "Deletes it: no tag points to it and no tagged index lists it"
    correct: true
  - text: "Keeps it, because its subject is a tagged image"
    why: "Marking follows a manifest's config and layers, and an index's manifests. The subject is not followed."
  - text: "Keeps it, because all referrers are kept"
    why: "The registry doesn't know what a referrer is. It only sees untagged manifests."
explain: "Without the referrers API, a referrer survives --delete-untagged only if a tagged fallback index lists it."
```

## BuildKit attestations are not referrers

The SBOM and provenance attestations that *Image provenance and scanning basics* in [[security]] reads are stored differently. `team/multi:1`, built with BuildKit and pushed from node1:

```console runnable
$ oras discover --plain-http localhost:5000/team/multi:1; crane manifest --insecure localhost:5000/team/multi:1 | jq -c '.manifests[] | {digest: .digest[7:19], platform: .platform.architecture, type: .annotations["vnd.docker.reference.type"]}'
localhost:5000/team/multi@sha256:98047b16555b8b70a0f8a2b5e548109815491c55f3dba11d6c5836279c6920d6
{"digest":"073d7b28a27a","platform":"arm64","type":null}
{"digest":"340d3b3dea02","platform":"unknown","type":"attestation-manifest"}
```

- `oras discover` finds nothing.
- The image's **index** holds two manifests: the arm64 image, and an attestation manifest with platform `unknown` and the annotation `vnd.docker.reference.type: attestation-manifest`.

An attestation is part of the index and has the same digest as the image. Anything that copies the index copies the attestations. A referrer is a separate manifest next to the image, and is copied only by tools that look for it. [[supply-chain-security]] reads attestations in depth.

## Copying an image with what is attached

`docker pull`, `docker tag` and `docker push` to another repository:

```console runnable
$ docker pull -q localhost:5000/lab/app:1; docker tag localhost:5000/lab/app:1 localhost:5000/prod2/app:1; docker push -q localhost:5000/prod2/app:1; crane digest --insecure localhost:5000/prod2/app:1; oras discover --plain-http localhost:5000/prod2/app:1; docker rmi localhost:5000/lab/app:1 localhost:5000/prod2/app:1 >/dev/null
localhost:5000/lab/app:1
localhost:5000/prod2/app:1
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5000/prod2/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

The same digest, and no referrers: Docker copies the image and nothing else. A verifier that looks for the signature in `prod2/app` finds none. For a multi-platform image it is worse: unless the host holds every platform, Docker pushes only its own, under a new digest, as *Manifest lists with imagetools* in [[multi-platform-and-cache]] shows.

`oras cp` without `-r` copies the image only too:

```console runnable
$ oras cp --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5100/plain/app:1 >/dev/null; oras discover --plain-http localhost:5100/plain/app:1
localhost:5100/plain/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

`oras cp -r` copies the image and, recursively, its referrers:

```console runnable
$ oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5000/prod/app:1; oras discover --plain-http localhost:5000/prod/app:1; curl -s localhost:5000/v2/prod/app/tags/list
Mounted 959c0ba84400 sbom.spdx.json
Mounted 44136fa355b3 application/vnd.oci.empty.v1+json
Mounted e09dd31eab4f application/vnd.oci.image.config.v1+json
Mounted 16fc4f52163f application/vnd.oci.image.layer.v1.tar+gzip
Copying 2e1a7aa4cbc4 application/vnd.oci.image.manifest.v1+json
Copied  2e1a7aa4cbc4 application/vnd.oci.image.manifest.v1+json
Copying 4e6a8aa06d1b application/vnd.oci.image.manifest.v1+json
Copied  4e6a8aa06d1b application/vnd.oci.image.manifest.v1+json
Copied [registry] localhost:5000/lab/app:1 => [registry] localhost:5000/prod/app:1
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5000/prod/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:4e6a8aa06d1b13e7450e904cd4d0de453cd79e92f16c3889bf072b741d29768e
        └── [annotations]
            └── org.opencontainers.image.created: "2026-10-05T04:40:52Z"
{"name":"prod/app","tags":["1","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"]}
```

- **`Mounted`**: within one registry, oras mounts the blobs from `lab/app` instead of uploading them, the cross-repository mount of *The registry HTTP API*.
- **`Copied`**: the image's manifest, then the SBOM's.
- The digest is unchanged, so signatures of that digest stay valid.
- **`prod/app` has a fallback tag**: oras rebuilt the list in the new repository, because `registry:3` sent no `OCI-Subject` there either.

Between two kinds of registry, each side keeps its own mechanism. From `registry:3` to zot:

```console runnable
$ oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5100/prod/app:1 | tail -2; oras discover --plain-http localhost:5100/prod/app:1; curl -s localhost:5100/v2/prod/app/tags/list; echo
Copied [registry] localhost:5000/lab/app:1 => [registry] localhost:5100/prod/app:1
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5100/prod/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:a23ac32ce0d993c366694f94f60832c50b0eea5ce976b79e1dac7173215269d9
        └── [annotations]
            └── org.opencontainers.image.created: "2026-10-05T04:43:30Z"
{"name":"prod/app","tags":["1"]}
```

On zot, the SBOM is found through the API, and there is no fallback tag. From zot back to `registry:3`:

```console runnable
$ oras cp -r --from-plain-http --to-plain-http localhost:5100/lab/app:1 localhost:5000/back/app:1 | tail -1; curl -s localhost:5000/v2/back/app/tags/list; oras discover --plain-http localhost:5000/back/app:1 | grep -c '^[├└]'
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
{"name":"back/app","tags":["1","sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"]}
4
```

On `registry:3`, `back/app` gets a fallback tag, listing the four referrers that zot had: the SBOM, the report, the note and the approval.

Referrers of referrers come along. A copy run just after the garbage collection above, while the registry was still stopped, then again after starting it:

```console runnable
$ oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5100/prod/app:1 2>&1 | head -1; docker start registry >/dev/null; sleep 2; oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5100/prod/app:1 | grep -c '^Copied '; oras discover --plain-http localhost:5100/prod/app:1 | grep -v -e annotations -e created
Error: failed to resolve 1: Head "http://localhost:5000/v2/lab/app/manifests/1": dial tcp [::1]:5000: connect: connection refused
11
localhost:5100/prod/app@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
├── application/vnd.lab.scan.v1
│   └── sha256:79e39f9b71951cd4e542af3c1dbe6f1b72b44d566ee354845de2bfd0399a03f9
└── application/spdx+json
    └── sha256:b20f1831198bbdcfd6be2f0950dd0dbcb197f50fdf8b87e6a5095f3b7f379c4c
        └── application/vnd.lab.signature.v1
            └── sha256:fb42a875a58665c68fda5ed04dac0d983b82432c9991c824dda36e74d627db89
```

- **`connection refused`**: nothing listens on port 5000 while the registry is stopped, which is why garbage collection is safe to run then.
- **`11`** lines begin with `Copied`: ten objects (the image's manifest, config and layer, the empty config, and the manifest and file of each of the three referrers) and the final summary.
- On zot the signature is under the SBOM, as on `registry:3`.

Promote images between registries this way, or with tools that do the same, such as `regctl image copy --referrers`. *Promote by digest* in [[ci-cd]] compares the tools.

## Practice

```task
id: push-policy
title: Push a policy file
goal: |
  Push `~/lab/reg/art/policy.json` to the registry on port 5000 as **lab/policy:v1**, an artifact of type **application/vnd.lab.policy.v1+json**, with the file's media type **application/json**. `oras pull` must give back `policy.json`.
hints:
  - "`oras push --plain-http REF --artifact-type TYPE FILE:MEDIATYPE`."
  - "Run it from the file's directory, so the title annotation is just the file name."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/art
  printf '{"deny":["privileged","host-network"]}\n' > /home/learner/lab/reg/art/policy.json
checks:
  - name: lab/policy:v1 has the artifact type
    run: oras manifest fetch --plain-http localhost:5000/lab/policy:v1 | jq -r .artifactType
    expect: application/vnd.lab.policy.v1+json
  - name: Its one layer is policy.json, as application/json
    run: oras manifest fetch --plain-http localhost:5000/lab/policy:v1 | jq -r '.layers | length, .[0].mediaType, .[0].annotations["org.opencontainers.image.title"]'
    expect: |-
      1
      application/json
      policy.json
  - name: oras pull gives the file back
    run: rm -rf /tmp/.policy && oras pull --plain-http -o /tmp/.policy localhost:5000/lab/policy:v1 >/dev/null && cat /tmp/.policy/policy.json
    expect: '{"deny":["privileged","host-network"]}'
solution: |
  cd /home/learner/lab/reg/art
  oras push --plain-http localhost:5000/lab/policy:v1 --artifact-type application/vnd.lab.policy.v1+json policy.json:application/json
```

```task
id: attach-reports
title: Attach an SBOM and a scan report
goal: |
  In `~/lab/reg/art`, `sbom.spdx.json` and `scan.txt` describe the image **team/api:1** on the registry at port 5000. Attach them to it: the SBOM as type **application/spdx+json**, the report as type **application/vnd.lab.scan.v1**. The image's digest must not change.
hints:
  - "`oras attach --plain-http localhost:5000/team/api:1 --artifact-type TYPE FILE`."
  - "`oras discover --plain-http localhost:5000/team/api:1` shows what is attached."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/art
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
  crane digest --insecure localhost:5000/team/api:1 > /home/learner/lab/reg/art/.api-digest
  printf '{"spdxVersion":"SPDX-2.3","name":"team/api"}\n' > /home/learner/lab/reg/art/sbom.spdx.json
  printf 'critical: 0\nhigh: 1\n' > /home/learner/lab/reg/art/scan.txt
checks:
  - name: team/api:1 has both referrers
    run: oras discover --plain-http --format json localhost:5000/team/api:1 | jq -r '[.referrers[].artifactType] | sort | .[]'
    expect: |-
      application/spdx+json
      application/vnd.lab.scan.v1
  - name: The image's digest did not change
    run: '[ "$(crane digest --insecure localhost:5000/team/api:1)" = "$(cat /home/learner/lab/reg/art/.api-digest)" ] && echo same'
    expect: same
solution: |
  cd /home/learner/lab/reg/art
  oras attach --plain-http localhost:5000/team/api:1 --artifact-type application/spdx+json sbom.spdx.json
  oras attach --plain-http localhost:5000/team/api:1 --artifact-type application/vnd.lab.scan.v1 scan.txt
```

```task
id: promote-with-referrers
title: Promote an image with its reports
goal: |
  Copy **team/api:1**, with everything attached to it, to **prod/api:1** on the same registry. `prod/api:1` must have the same digest and the same referrers.
hints:
  - "`oras cp -r` copies referrers too; the registry is plain HTTP on both sides."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/art && cd /home/learner/lab/reg/art
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  if [ "$(oras discover --plain-http --format json localhost:5000/team/api:1 2>/dev/null | jq '.referrers | length')" != 2 ]; then
    docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
    printf '{"spdxVersion":"SPDX-2.3","name":"team/api"}\n' > sbom.spdx.json
    printf 'critical: 0\nhigh: 1\n' > scan.txt
    oras attach --plain-http localhost:5000/team/api:1 --artifact-type application/spdx+json sbom.spdx.json >/dev/null
    oras attach --plain-http localhost:5000/team/api:1 --artifact-type application/vnd.lab.scan.v1 scan.txt >/dev/null
  fi
checks:
  - name: prod/api:1 has team/api:1's digest
    run: '[ "$(crane digest --insecure localhost:5000/prod/api:1)" = "$(crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
  - name: prod/api:1 has both referrers
    run: oras discover --plain-http --format json localhost:5000/prod/api:1 | jq -r '[.referrers[].artifactType] | sort | .[]'
    expect: |-
      application/spdx+json
      application/vnd.lab.scan.v1
solution: |
  oras cp -r --from-plain-http --to-plain-http localhost:5000/team/api:1 localhost:5000/prod/api:1
```

```task
id: detach-report
title: Remove an attached report
goal: |
  **team/web:1** on the registry at port 5000 has two referrers: an SBOM (**application/spdx+json**) and a scan report (**application/vnd.lab.scan.v1**). Delete the scan report from the registry so that clients no longer find it, and keep the image and its SBOM.
hints:
  - "`oras discover --plain-http --format json localhost:5000/team/web:1` gives each referrer's digest."
  - "registry:3 has no referrers API. A plain `DELETE` removes the manifest but leaves it in the list under the fallback tag."
  - "`oras manifest delete --plain-http --force localhost:5000/team/web@sha256:…` updates the list, then deletes."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/art && cd /home/learner/lab/reg/art
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/web:1 && docker push -q localhost:5000/team/web:1 >/dev/null
  docker rmi localhost:5000/team/web:1 >/dev/null
  crane digest --insecure localhost:5000/team/web:1 > .web-digest
  A=$(cat .web-digest); curl -s -o /dev/null -X DELETE localhost:5000/v2/team/web/manifests/sha256-${A#sha256:}
  printf '{"spdxVersion":"SPDX-2.3","name":"team/web"}\n' > web-sbom.json
  printf 'critical: 2\n' > web-scan.txt
  oras attach --plain-http localhost:5000/team/web:1 --artifact-type application/spdx+json web-sbom.json >/dev/null
  oras attach --plain-http localhost:5000/team/web:1 --artifact-type application/vnd.lab.scan.v1 web-scan.txt >/dev/null
  oras discover --plain-http --format json localhost:5000/team/web:1 | jq -r '.referrers[] | select(.artifactType == "application/vnd.lab.scan.v1") | .digest' > .scan-digest
checks:
  - name: Clients find only the SBOM
    run: oras discover --plain-http --format json localhost:5000/team/web:1 | jq -r '[.referrers[].artifactType] | join(",")'
    expect: application/spdx+json
  - name: The report's manifest is gone from the registry
    run: "curl -s -o /dev/null -w '%{http_code}\\n' -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/team/web/manifests/$(cat /home/learner/lab/reg/art/.scan-digest)"
    expect: "404"
  - name: The image's digest did not change
    run: '[ "$(crane digest --insecure localhost:5000/team/web:1)" = "$(cat /home/learner/lab/reg/art/.web-digest)" ] && echo same'
    expect: same
solution: |
  S=$(oras discover --plain-http --format json localhost:5000/team/web:1 | jq -r '.referrers[] | select(.artifactType == "application/vnd.lab.scan.v1") | .digest')
  oras manifest delete --plain-http --force localhost:5000/team/web@$S
```

```mistakes Common mistakes
- **Promoting with docker push or `oras cp` without `-r`.** Signatures and SBOMs stay in the old repository. Copy with referrers.
- **Deleting `sha256-…` tags as clutter.** On registries without the referrers API, they are the only way to find referrers, and `--delete-untagged` then removes the referrers themselves.
- **Pushing or deleting referrers with a tool that ignores fallback tags.** On registry:3 the list goes stale: a pushed referrer is never found, a deleted one is still listed.
- **Expecting registry:3 to keep old lists tidy.** Each oras attach leaves the previous list as an untagged index, until garbage collection.
- **Expecting BuildKit attestations in oras discover.** They live inside the image's index, not as referrers.
- **Attaching to a tag and expecting the tag to carry it.** A subject is a digest. Push a new image under the same tag, and the referrers stay with the old digest.
- **Running an artifact.** The Engine pulls it, but there is no command and no filesystem.
```
