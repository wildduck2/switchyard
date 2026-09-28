---
id: oci-artifacts-and-referrers
title: OCI artifacts and referrers
summary: "A registry stores more than images. Helm charts, signatures, SBOMs, scan reports and policy files travel as OCI artifacts, in the same manifests and blobs. Push and pull artifacts with oras, attach them to an image as referrers, find them again through the referrers API or its fallback tag, and copy an image together with everything attached to it."
minutes: 15
objectives:
  - Push and pull an OCI artifact with oras, and read its manifest
  - Attach artifacts to an image, and discover them with the referrers API or the fallback tag
  - Copy an image with its referrers, and know what a plain docker push leaves behind
sources:
  - title: "OCI image spec: artifacts guidance"
    url: https://github.com/opencontainers/image-spec/blob/main/artifacts-guidance.md
  - title: "OCI distribution spec: listing referrers"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#listing-referrers
  - title: ORAS documentation
    url: https://oras.land/docs/
resources:
  - title: oras
    url: https://github.com/oras-project/oras
    kind: tool
    note: "The command line client for OCI artifacts used in this lesson."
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

An image is one kind of content the registry stores: a manifest whose config is an image config and whose layers are filesystem tarballs. The same manifest format carries anything else, with other media types:

- **Helm charts**, installed with `helm install oci://…`;
- **signatures** from cosign and Notation, and **SBOMs** and **scan reports** about an image;
- policy bundles, WebAssembly modules, machine learning models.

These are **OCI artifacts**. The registry does not care what the bytes are; the `artifactType` field says what they mean to the tools that read them.

## Pushing and pulling with oras

`oras` is a client for artifacts. `oras push` uploads files as layers, each with a media type after the colon, and writes the manifest:

```console
$ oras push --plain-http localhost:5000/lab/policy:v1 --artifact-type application/vnd.lab.policy.v1 policy.json:application/json
Uploaded  3242273ebea9 policy.json
Uploaded  44136fa355b3 application/vnd.oci.empty.v1+json
Uploaded  09d368ee0ad9 application/vnd.oci.image.manifest.v1+json
Pushed [registry] localhost:5000/lab/policy:v1
ArtifactType: application/vnd.lab.policy.v1
Digest: sha256:09d368ee0ad993952f9c1a7c4753ab428bcf1d2785e8a8aec82c3475ce61cc25
```

```console
$ oras manifest fetch --plain-http localhost:5000/lab/policy:v1 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.lab.policy.v1",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "size": 2,
    "data": "e30="
  },
  "layers": [
    {
      "mediaType": "application/json",
      "digest": "sha256:3242273ebea931e1a9ee16afbf081c82ab26df627ba7a5b27bee9d8a4df0a6ce",
      "size": 22,
      "annotations": {
        "org.opencontainers.image.title": "policy.json"
      }
    }
  ],
  "annotations": {
    "org.opencontainers.image.created": "2026-09-28T05:34:56Z"
  }
}
```

- **`artifactType`** says what the artifact is. Tools choose their own types; this one is made up for the lab.
- **The config is the empty descriptor**: the two bytes `{}`, whose base64, `e30=`, is embedded in `data`, so clients need not fetch it.
- **`org.opencontainers.image.title`** is the file name `oras pull` writes the layer to.

`oras pull` writes the files back into a directory, `-o` choosing which. The Docker Engine pulls whatever a manifest points to, so `docker pull` of an artifact succeeds and it even appears in `docker image ls`, but there is nothing to run:

```console
$ docker run --rm localhost:5000/lab/policy:v1
docker: Error response from daemon: no command specified
```

```quiz
id: artifact-config
question: "What makes the manifest of `lab/policy:v1` an artifact rather than an image?"
options:
  - text: "Its artifactType, its empty config and its layer's media type, none of them an image's"
    correct: true
  - text: "It is stored in a separate area of the registry"
    why: "Artifacts use the same manifests and blobs, in the same repositories."
  - text: "Its tag starts with v"
    why: "Tags mean nothing to the format."
explain: "An artifact is an OCI manifest whose types say it is not a container image."
```

## Attaching artifacts to an image

An SBOM or a signature is about one image. `oras attach` pushes an artifact whose manifest has a **`subject`**: the descriptor of the image it refers to. The image is not changed, and its digest stays the same.

```console
$ oras attach --plain-http localhost:5000/lab/app:1 --artifact-type application/vnd.lab.sbom.v1 sbom.txt:text/plain
Attached to [registry] localhost:5000/lab/app@sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
Digest: sha256:fc92d6acaae400affa4b419af97f60679ff3726899b530b777761141055302eb
$ oras manifest fetch --plain-http localhost:5000/lab/app@sha256:fc92d6ac… | jq -c .subject
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d","size":1025}
```

Artifacts that name an image as their subject are its **referrers**. `oras discover` lists them:

```console
$ oras discover --plain-http localhost:5000/lab/app:1
localhost:5000/lab/app@sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
├── application/vnd.lab.sbom.v1
│   └── sha256:fc92d6acaae400affa4b419af97f60679ff3726899b530b777761141055302eb
└── application/vnd.lab.scan.v1
    └── sha256:2612feabf91c4a6a80327b3f299627c434ed700a6324c87f0c333ed798fb0b2a
```

## Finding referrers: the API and the fallback tag

The subject points from the artifact to the image. To go the other way, from an image to what refers to it, there are two mechanisms:

```diagram referrers-graph
Referrers point to their subject by digest. Clients find them through the referrers API, or, where the registry has none, through a tag named after the subject's digest.
```

- **The referrers API**, from version 1.1 of the OCI Distribution specification: `GET /v2/<name>/referrers/<digest>` returns an index of the referrers, which `?artifactType=` can filter. The registry maintains it.
- **The fallback tag**, for registries without the API: clients keep an index of the referrers themselves, under a tag made from the subject's digest, `sha256-<hex>`.

registry:3 has no referrers API, which you can see by asking it, and by forcing oras to use it:

```console
$ curl -s localhost:5000/v2/lab/app/referrers/sha256:2604…
404 page not found
$ oras discover --plain-http --distribution-spec v1.1-referrers-api localhost:5000/lab/app:1
Error: failed to query referrers API: unsupported
$ curl -s localhost:5000/v2/lab/app/tags/list
{"name":"lab/app","tags":["1","sha256-260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d"]}
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/lab/app/manifests/sha256-260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d | jq -c '.manifests[] | {artifactType, digest}'
{"artifactType":"application/vnd.lab.sbom.v1","digest":"sha256:fc92d6acaae400affa4b419af97f60679ff3726899b530b777761141055302eb"}
{"artifactType":"application/vnd.lab.scan.v1","digest":"sha256:2612feabf91c4a6a80327b3f299627c434ed700a6324c87f0c333ed798fb0b2a"}
```

So oras fell back to the tag, with no option needed. The tag shows in tag lists, which scripts that list tags should skip. Both mechanisms are keyed by **digest**: delete the image, and its referrers and the fallback tag stay; push the same image again, and they are attached again.

BuildKit's attestations, which [[security]] used for SBOMs and provenance, are stored differently: as extra manifests inside the image's own index, marked with the annotation `vnd.docker.reference.type: attestation-manifest`. They travel with the index. Referrers are separate manifests next to the image.

```quiz
id: fallback-tag
question: "A script that deletes old tags from registry:3 also deletes `sha256-2604…`. What breaks?"
options:
  - text: "Clients can no longer find the SBOM and report attached to that image, although they are still stored"
    correct: true
  - text: "The image sha256:2604… itself is deleted"
    why: "The fallback tag points to an index of referrers, not to the image."
  - text: "Nothing: oras uses the referrers API instead"
    why: "registry:3 has no referrers API; the tag is the only way to find them."
explain: "On registries without the API, the fallback tag is the list of referrers."
```

## Copying an image with what is attached

A `docker pull` and `docker push` to another repository copy the image and nothing else: its referrers stay behind, and a verifier that looks for the signature in the new place finds none. For a multi-platform image it is worse: unless the host holds every platform, Docker pushes only its own platform's image, under a new digest, as [[multi-platform-and-cache]] shows.

```console
$ oras discover --plain-http localhost:5000/prod2/app:1
localhost:5000/prod2/app@sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
```

`oras copy -r` copies the image and, recursively, its referrers. The digest stays the same, so the signatures stay valid:

```console
$ oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/app:1 localhost:5000/prod/app:1
Copied [registry] localhost:5000/lab/app:1 => [registry] localhost:5000/prod/app:1
Digest: sha256:260479a1cfaf304c4c20da7f8405d3ce313513dcd534bb743257bdd2fe0f3e2d
```

Promote images between registries this way, or with tools that do the same, such as `cosign copy` or `regctl image copy --referrers`.

## Practice

```task
id: push-policy
title: Push a policy file
goal: |
  Push `/root/lab/reg/art/policy.json` to the registry on port 5000 as **lab/policy:v1**, an artifact of type **application/vnd.lab.policy.v1+json**, with the file's media type **application/json**. `oras pull` must give back `policy.json`.
hints:
  - "`oras push --plain-http REF --artifact-type TYPE FILE:MEDIATYPE`."
  - "Run it from the file's directory, so the title annotation is just the file name."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /root/lab/reg/art
  printf '{"deny":["privileged","host-network"]}\n' > /root/lab/reg/art/policy.json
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
  cd /root/lab/reg/art
  oras push --plain-http localhost:5000/lab/policy:v1 --artifact-type application/vnd.lab.policy.v1+json policy.json:application/json
```

```task
id: attach-reports
title: Attach an SBOM and a scan report
goal: |
  In `/root/lab/reg/art`, `sbom.spdx.json` and `scan.txt` describe the image **team/api:1** on the registry at port 5000. Attach them to it: the SBOM as type **application/spdx+json**, the report as type **application/vnd.lab.scan.v1**. The image's digest must not change.
hints:
  - "`oras attach --plain-http localhost:5000/team/api:1 --artifact-type TYPE FILE`."
  - "`oras discover --plain-http localhost:5000/team/api:1` shows what is attached."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /root/lab/reg/art
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
  crane digest --insecure localhost:5000/team/api:1 > /root/lab/reg/art/.api-digest
  printf '{"spdxVersion":"SPDX-2.3","name":"team/api"}\n' > /root/lab/reg/art/sbom.spdx.json
  printf 'critical: 0\nhigh: 1\n' > /root/lab/reg/art/scan.txt
checks:
  - name: team/api:1 has both referrers
    run: oras discover --plain-http --format json localhost:5000/team/api:1 | jq -r '[.referrers[].artifactType] | sort | .[]'
    expect: |-
      application/spdx+json
      application/vnd.lab.scan.v1
  - name: The image's digest did not change
    run: '[ "$(crane digest --insecure localhost:5000/team/api:1)" = "$(cat /root/lab/reg/art/.api-digest)" ] && echo same'
    expect: same
solution: |
  cd /root/lab/reg/art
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
  mkdir -p /root/lab/reg/art && cd /root/lab/reg/art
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

```mistakes Common mistakes
- **Promoting with docker push.** The signatures and SBOMs stay in the old repository; copy with referrers.
- **Deleting `sha256-…` tags as clutter.** On registries without the referrers API, they are how referrers are found.
- **Expecting BuildKit attestations in oras discover.** They live inside the image's index, not as referrers.
- **Running an artifact.** The engine pulls it, but it is not an image.
```
