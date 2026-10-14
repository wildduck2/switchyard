---
id: sign-and-publish
title: Sign and publish
summary: "Sign the digest that Bake pushed with the team's key and an annotation naming the release, without any public service. Then read what the registry holds for the signature: the fallback tag, the signature manifest and its subject, and the Sigstore bundle inside it with its signed statement. Verify it, see how verification fails, and sign every platform with --recursive."
minutes: 32
objectives:
  - Sign a release by the digest its build pushed, with an annotation
  - Read the signature manifest, its subject and its Sigstore bundle in a registry without the referrers API
  - Verify a signature with a public key and a required annotation, and read why verification fails
  - Sign every manifest of a multi-platform index with --recursive
sources:
  - title: "Signing containers with cosign"
    url: https://docs.sigstore.dev/cosign/signing/signing_with_containers/
  - title: "Verifying signatures with cosign"
    url: https://docs.sigstore.dev/cosign/verifying/verify/
  - title: "OCI distribution: listing referrers"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md#listing-referrers
resources:
  - title: "Sigstore bundle format"
    url: https://docs.sigstore.dev/about/bundle/
    kind: spec
    note: "What the bundle v0.3 in each signature manifest holds."
  - title: "in-toto Statement v1"
    url: https://github.com/in-toto/attestation/blob/main/spec/v1/statement.md
    kind: spec
    note: "The statement cosign signs: a subject by digest, a predicate type and a predicate."
---

## Which digest to sign

Bake wrote the digest it pushed into `meta.json`:

```console runnable
$ cd /home/learner/lab/release
$ digest=$(jq -r '.status["containerimage.digest"]' meta.json)
$ echo $digest
sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
```

This is the digest of the **index**: the one that lists both platforms and their attestations. It is what the stack will run, so it is what the team signs.

Reading it from `meta.json` rather than asking the registry what `status:1` points to matters in a pipeline: between the push and the signature, someone could push another image as `status:1`, and the pipeline would sign that one. The metadata file records what this build pushed, whatever the tag says later.

## Signing

```console runnable
$ export COSIGN_PASSWORD=lab-pass
$ cosign sign --yes --key cosign.key --signing-config offline.json -a release=1 127.0.0.1:5000/status@$digest
Signing artifact...
```

- **`--key cosign.key`** signs with the team's private key. cosign reads the password to decrypt it from `COSIGN_PASSWORD`; without the variable it asks for it.
- **`--signing-config offline.json`** is the configuration from the brief, which lists no services. Nothing is sent to Fulcio or Rekor: the signature goes only to the registry.
- **`-a release=1`** adds the annotation `release=1` to what is signed. A verifier can require it, so a signature made for release 1 cannot be passed off as the approval of another release. `-a` can be repeated.
- **`--yes`** skips cosign's confirmation prompts. A pipeline has no one to answer them.
- **`127.0.0.1:5000/status@$digest`** names the image by digest.

cosign 3.0.6 prints one line, and the exit code says whether it worked.

Given a tag instead, cosign warns, and then signs whatever the tag points to at that moment:

```console runnable
$ cosign sign --yes --key cosign.key --signing-config offline.json 127.0.0.1:5000/status:1
WARNING: Image reference 127.0.0.1:5000/status:1 uses a tag, not a digest, to identify the image to sign.
    This can lead you to sign a different image than the intended one. Please use a
    digest (example.com/ubuntu@sha256:abc123...) rather than tag
    (example.com/ubuntu:latest) for the input to cosign. The ability to refer to
    images by tag will be removed in a future release.

Signing artifact...
```

## What the registry holds

### The fallback tag

A signature is an OCI **referrer**: a manifest of its own whose `subject` is the image it signs ([[registries-and-distribution]]). A registry that implements the referrers API answers `GET /v2/<name>/referrers/<digest>` with the list of them. `registry:3` does not:

```console runnable
$ curl -s -w '\n%{http_code}\n' 127.0.0.1:5000/v2/status/referrers/$digest
404 page not found

404
```

So cosign uses the **fallback** the OCI distribution specification defines: an index stored under a tag named after the digest, with `sha256:` turned into `sha256-`:

```console runnable
$ curl -s 127.0.0.1:5000/v2/status/tags/list
{"name":"status","tags":["1","sha256-f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550"]}
$ crane manifest 127.0.0.1:5000/status:sha256-${digest#sha256:} | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "size": 875,
      "digest": "sha256:95eebe05f580b3b72e99c79f432d828af9e4c4f503a70f9c7ded649b7e4b21f2",
      "artifactType": "application/vnd.oci.empty.v1+json"
    }
  ]
}
```

- `${digest#sha256:}` is the shell removing the prefix `sha256:` from the variable.
- The index lists one manifest per referrer: here one signature, `sha256:95eebe05…`. Each later signature of the same digest adds an entry to this index.
- `artifactType` in the fallback index reads `application/vnd.oci.empty.v1+json`, the type of the manifest's empty config; the manifest itself says what it is.

### The signature manifest

```console runnable
$ crane manifest 127.0.0.1:5000/status@sha256:95eebe05f580b3b72e99c79f432d828af9e4c4f503a70f9c7ded649b7e4b21f2 | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.empty.v1+json",
    "size": 2,
    "digest": "sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
    "artifactType": "application/vnd.dev.sigstore.bundle.v0.3+json"
  },
  "layers": [
    {
      "mediaType": "application/vnd.dev.sigstore.bundle.v0.3+json",
      "size": 675,
      "digest": "sha256:4cce9166c96354ff281ec7368c2e65a8085999256ac0dfe4da2dac57d6568458"
    }
  ],
  "annotations": {
    "dev.sigstore.bundle.content": "dsse-envelope",
    "dev.sigstore.bundle.predicateType": "https://sigstore.dev/cosign/sign/v1",
    "org.opencontainers.image.created": "2026-09-28T19:15:05Z"
  },
  "subject": {
    "mediaType": "application/vnd.oci.image.index.v1+json",
    "size": 1609,
    "digest": "sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550"
  },
  "artifactType": "application/vnd.dev.sigstore.bundle.v0.3+json"
}
```

- **`artifactType: application/vnd.dev.sigstore.bundle.v0.3+json`**: this manifest is a Sigstore bundle, not an image.
- **`config`** is the OCI empty config, `{}`, 2 bytes: an artifact has no image config.
- **`layers`** holds one blob, the bundle, 675 bytes.
- **`annotations`**: the bundle holds a DSSE envelope, the predicate type is cosign's signature type, and the time it was made.
- **`subject`** is the index of release 1: its media type, size and digest. This is the link from the signature to the release.

`cosign tree` draws the same thing:

```console runnable
$ cosign tree 127.0.0.1:5000/status@$digest
📦 Supply Chain Security Related artifacts for an image: 127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
└── 🔗 https://sigstore.dev/cosign/sign/v1 artifacts via OCI referrer: 127.0.0.1:5000/status@sha256:95eebe05f580b3b72e99c79f432d828af9e4c4f503a70f9c7ded649b7e4b21f2
   └── 🍒 sha256:4cce9166c96354ff281ec7368c2e65a8085999256ac0dfe4da2dac57d6568458
```

The package is the release, the link is the signature manifest, and the cherry is the bundle blob.

### The bundle

```console runnable
$ crane blob 127.0.0.1:5000/status@sha256:4cce9166c96354ff281ec7368c2e65a8085999256ac0dfe4da2dac57d6568458 | jq '{mediaType, hint: .verificationMaterial.publicKey.hint, tlogEntries: (.verificationMaterial.tlogEntries // [] | length), payloadType: .dsseEnvelope.payloadType}'
{
  "mediaType": "application/vnd.dev.sigstore.bundle.v0.3+json",
  "hint": "5zQ3zSY/8mSJvym4JHyY7LFaHk3zGVxA69QPEVFYEFE=",
  "tlogEntries": 0,
  "payloadType": "application/vnd.in-toto+json"
}
```

- **`verificationMaterial.publicKey.hint`** names the key that signed, without including it: it is the SHA-256 of the public key, in base64. A key-signed bundle carries no certificate; the verifier must already have the public key.
- **`tlogEntries: 0`**: no transparency log entry, because `offline.json` lists no log. A signature made with cosign's default configuration would have one here, and would be public.
- **`dsseEnvelope`** holds what was signed, `payload`, in base64, its type, and the signature, `signatures[0].sig`.

The hint is easy to check against `cosign.pub`:

```console runnable
$ openssl pkey -pubin -in cosign.pub -outform DER | openssl dgst -sha256 -binary | base64
5zQ3zSY/8mSJvym4JHyY7LFaHk3zGVxA69QPEVFYEFE=
```

`openssl pkey -pubin -in cosign.pub -outform DER` converts the public key from PEM to its binary form, `openssl dgst -sha256 -binary` hashes it, and `base64` encodes the hash.

The payload is an **in-toto statement**:

```console runnable
$ crane blob 127.0.0.1:5000/status@sha256:4cce9166c96354ff281ec7368c2e65a8085999256ac0dfe4da2dac57d6568458 | jq -r .dsseEnvelope.payload | base64 -d | jq .
{
  "_type": "https://in-toto.io/Statement/v1",
  "subject": [
    {
      "digest": {
        "sha256": "f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550"
      },
      "annotations": {
        "release": "1"
      }
    }
  ],
  "predicateType": "https://sigstore.dev/cosign/sign/v1",
  "predicate": {}
}
```

- **`subject`** is the digest signed, and the annotations from `-a`. They are inside the signed payload: changing `release` to `2` would break the signature.
- **`predicateType`** says this statement is a plain cosign signature; attestations such as a signed SBOM or OpenVEX document use other predicate types, with the document in `predicate` ([[supply-chain-security]]).

## Verifying

```console runnable
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5000/status@$digest
WARNING: Skipping tlog verification is an insecure practice that lacks transparency and auditability verification for the signature.

Verification for 127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550 --
The following checks were performed on each of these signatures:
  - The specified annotations were verified.
  - The cosign claims were validated
  - Existence of the claims in the transparency log was verified offline
  - The signatures were verified against the specified public key

[{"critical":{"identity":{"docker-reference":"127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550"},"image":{"docker-manifest-digest":"sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550"},"type":"https://sigstore.dev/cosign/sign/v1"},"optional":{"release":"1"}}]
```

- **`--key cosign.pub`** verifies with the public key: only the holder of `cosign.key` could have made a signature it accepts.
- **`--insecure-ignore-tlog=true`** says that no transparency log entry is expected. cosign warns about it on standard error, every time. The line about the log being "verified offline" is printed anyway; with this flag there was nothing to check.
- **`-a release=1`** requires the annotation.
- The **checks** list says what passed: the annotations, the claims (the signed digest is the digest asked for), and the signature against the key.
- The **JSON** on standard output is one entry per valid signature: `critical` is what was signed, and `optional` the annotations.

The exit code is what a script uses: `0` when at least one signature passes every check.

Verification fails, with exit code `1`, when a check does not pass:

```console runnable
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=2 127.0.0.1:5000/status@$digest
WARNING: Skipping tlog verification is an insecure practice that lacks transparency and auditability verification for the signature.
Error: no matching attestations: missing or incorrect annotation
error during command execution: no matching attestations: missing or incorrect annotation
```

And when there is no signature at all, as for the arm64 image inside release 1:

```console runnable
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true 127.0.0.1:5000/status@$(crane digest 127.0.0.1:5000/status:1 --platform linux/arm64)
Error: no signatures found
error during command execution: no signatures found
```

`crane digest --platform linux/arm64` prints the digest of the arm64 manifest. Signing the index signed the index's digest, and nothing else: the manifests it lists have digests of their own, with no signature.

Note the exit code, because a pipeline should treat two outcomes differently. **`10` means nothing was signed**; `1` means something was signed and did not pass. "Nobody signed this" and "someone signed this and the signature is wrong" are different incidents, and the exit code is the only place that distinction appears. Both are measured below.

## Moving a signed release

A release approved in one registry usually has to appear in another: staging to production, or into an air-gapped network. The signature is a **separate manifest** under its own tag, so whether it travels depends entirely on which tool you use, and the answers are not the ones you would guess.

The four runs below are a later pass over the same Bake target, so they have their own index digest, `sha256:10c997f1b79f…`, rather than release 1's - a build with new timestamps produces a new digest, unless it is pinned the way [[buildkit-builds]] shows. `$digest` below is that one, signed the same way with `-a release=1`.

**`docker pull` and `docker push` do not move the release at all.** Not just the signature - the release:

```console runnable
$ docker pull -q 127.0.0.1:5000/status:1
$ docker image ls --tree 127.0.0.1:5000/status:1
IMAGE                     ID             DISK USAGE   CONTENT SIZE   EXTRA
127.0.0.1:5000/status:1   10c997f1b79f       8.43MB         2.52MB
├─ linux/amd64            be07f5ee3dec           0B             0B
└─ linux/arm64            018a306089bb       8.42MB         2.51MB
$ docker tag 127.0.0.1:5000/status:1 127.0.0.1:5001/status:1
$ docker push -q 127.0.0.1:5001/status:1
$ crane digest 127.0.0.1:5001/status:1
sha256:018a306089bbcab44b0fc240dc9e0c0a7d03ff47230acfa8550b50e870287cf5
$ crane manifest 127.0.0.1:5001/status:1 | jq -r '.mediaType, (.manifests | length // 0)'
application/vnd.oci.image.manifest.v1+json
0
```

Read the two digests. The index is `10c997f1…`; what arrived is `018a3060…`, which the tree names as the **arm64 manifest** - the one platform this host holds. `amd64` shows `0B`, never downloaded, so it could not be pushed, and the two attestation manifests went the same way: a four-manifest index became a one-platform image, with a different digest and a different media type. `cosign verify` against the index digest then says `no signatures found` and exits `10`, which is true and is the least of the problems: nothing you signed is in that registry.

**`cosign copy` is deprecated, and it destroys the signature.** It says the first part itself:

```console runnable
$ cosign copy 127.0.0.1:5000/status:1 127.0.0.1:5002/status:1
Command "copy" is deprecated, there are several options you can use instead:
  - "oras copy -r" will copy images and referring artifacts
  - "cosign save" to write to disk, followed by "cosign load" for a new registry
  - "cosign download" followed by "cosign attach" to just copy the bundle
Copying 127.0.0.1:5000/status@sha256:018a306089bb… to 127.0.0.1:5002/status:sha256-018a306089bb…
Copying 127.0.0.1:5000/status@sha256:be07f5ee3dec… to 127.0.0.1:5002/status:sha256-be07f5ee3dec…
Copying 127.0.0.1:5000/status@sha256:10c997f1b79f… to 127.0.0.1:5002/status:sha256-10c997f1b79f…
Copying 127.0.0.1:5000/status@sha256:9e2c79b6cbe6… to 127.0.0.1:5002/status:sha256-9e2c79b6cbe6…
Copying 127.0.0.1:5000/status@sha256:96119fa32174… to 127.0.0.1:5002/status:sha256-96119fa32174…
Copying 127.0.0.1:5000/status@sha256:10c997f1b79f… to 127.0.0.1:5002/status:1...
$ echo $?
0
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true 127.0.0.1:5002/status@$digest
Error: no signatures found
$ echo $?
10
```

Exit `0`, the index arrives at the right digest, and the signature is gone. Look at where it wrote: **each manifest** went to a tag named `sha256-<that manifest's digest>` - and one of those names, `sha256-10c997f1b79f…`, is exactly the fallback tag the signature lives under. The same tag in the two registries, side by side:

```console runnable
$ crane manifest 127.0.0.1:5000/status:sha256-10c997f1b79f… | jq -c '{n: (.manifests|length), first: .manifests[0].digest}'
{"n":1,"first":"sha256:253fb4b027b53cd15929bf310f139ecb9ff295734e2a68062fbf90b64b150b81"}
$ crane manifest 127.0.0.1:5002/status:sha256-10c997f1b79f… | jq -c '{n: (.manifests|length), first: .manifests[0].digest}'
{"n":4,"first":"sha256:be07f5ee3dec248202acc6f25ce6cba132e64925ef973b848626c81e763fb49a"}
```

At the source, that tag is the referrers index with **one** entry: the signature, `253fb4b0…`. At the destination it is the release index with **four**, starting with the amd64 image - `cosign copy` overwrote the fallback tag with the image. The signature manifest was never copied, and the tag that would have found it now points at something else. A deprecation notice and exit `0` is the whole warning you get.

**`oras cp -r` does the job**, which is what that notice recommends:

```console runnable
$ oras cp -r --from-plain-http --to-plain-http 127.0.0.1:5000/status:1 127.0.0.1:5003/status:1
Copied  253fb4b027b5 application/vnd.oci.image.manifest.v1+json
Copied [registry] 127.0.0.1:5000/status:1 => [registry] 127.0.0.1:5003/status:1
Digest: sha256:10c997f1b79fab2b143bb257d08a82f9b4690b9231e3a6539cae6c3b90815b1d
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5003/status@$digest
Verification for 127.0.0.1:5003/status@sha256:10c997f1b79f… --
The following checks were performed on each of these signatures:
  - The specified annotations were verified.
  - The cosign claims were validated
  - Existence of the claims in the transparency log was verified offline
  - The signatures were verified against the specified public key
$ echo $?
0
```

`253fb4b027b5` in its output is the signature manifest, copied by name: that is what `-r`, for referrers, means. The index digest is unchanged, the annotation still verifies, and this is the command a promotion job should run. `--from-plain-http` and `--to-plain-http` are for an unauthenticated HTTP registry; a real pair of registries needs neither.

**`crane copy` moves the index faithfully and leaves the referrers behind**, which makes it the instructive case:

```console runnable
$ crane copy 127.0.0.1:5000/status:1 127.0.0.1:5004/status:1
$ crane digest 127.0.0.1:5004/status:1
sha256:10c997f1b79fab2b143bb257d08a82f9b4690b9231e3a6539cae6c3b90815b1d
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5004/status@$digest
Error: no signatures found
$ crane copy 127.0.0.1:5000/status:sha256-10c997f1b79f… 127.0.0.1:5004/status:sha256-10c997f1b79f…
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5004/status@$digest
Verification for 127.0.0.1:5004/status@sha256:10c997f1b79f… --
The following checks were performed on each of these signatures:
  - The specified annotations were verified.
  - The cosign claims were validated
…
$ echo $?
0
```

The right digest and no signature, until the fallback tag is copied too, by name - after which it verifies. Which is the entire mechanism in two commands: **a signature is a manifest under a tag, and a tool that copies images copies images.**

| Tool | Index digest | Signature | Verdict |
| --- | --- | --- | --- |
| `docker pull` + `push` | **changes** - one platform only | gone | not a copy of the release |
| `cosign copy` | preserved | **destroyed**, fallback tag overwritten | deprecated; do not use |
| `oras cp -r` | preserved | copied | use this |
| `crane copy` | preserved | left behind | fine if the fallback tag is copied too |

Verify after every promotion, in the registry promoted **to**, by digest. Three of these four exit `0` having not moved the thing that was approved.

### A valid signature from the wrong key

The third failure is the one a key rotation produces, and it reads unlike the other two:

```console runnable
$ cosign verify --key other/cosign.pub --insecure-ignore-tlog=true 127.0.0.1:5000/status@$digest
Error: no matching attestations: failed to verify signature: could not verify envelope: accepted signatures do not match threshold, Found: 0, Expected 1
$ echo $?
1
$ openssl pkey -pubin -in cosign.pub -outform DER | openssl dgst -sha256 -binary | base64
AhSds5zfezk9Z1+T0lTwZVPymmb5Uvt60vtNlelCmB4=
$ openssl pkey -pubin -in other/cosign.pub -outform DER | openssl dgst -sha256 -binary | base64
y/MOwqLB4qbOOrsBoatFI1oCXiDSmsGwxVNddpk+t3o=
```

`Found: 0, Expected 1` counts the signatures that satisfied the key supplied, not the signatures present: there is one, and this key does not match it. When that is the message, compare the bundle's `publicKey.hint` with the hash of the key being verified with - the same two commands as above, on this build's key pair. If they differ, the problem is the wrong public key, not a tampered image.

## Signing every platform

Some verifiers check the digest of the manifest for their own platform rather than the index. `--recursive` signs the index and every manifest it lists:

```console runnable
$ cosign sign --yes --recursive --key cosign.key --signing-config offline.json 127.0.0.1:5000/status@$digest
Signing artifact...
Signing artifact...
Signing artifact...
Signing artifact...
Signing artifact...
```

Five signatures: the index, the two images and the two attestation manifests, each with its own fallback tag, so `tags/list` grows from two entries to six. Each is a signature in its own right and carries only the annotations given on **this** command: the run above passed no `-a`, so `cosign verify -a release=1` against a platform's digest exits `1` even though the index's own earlier signature has the annotation. Pass the same `-a` flags to a `--recursive` signing that you passed to the index. The team's gate and stack use the index digest, so the pipeline signs only the index; `--recursive` is for when a consumer resolves the platform first.

```quiz
id: promote-tool
question: "A promotion job runs `cosign copy staging/app:1 prod/app:1`, which exits `0`. What does `cosign verify prod/app@<the same digest>` report?"
options:
  - "Verified: cosign copy moves the signature"
  - text: "no signatures found, exit 10: cosign copy overwrote the signature's fallback tag with the image"
    correct: true
  - "missing or incorrect annotation"
  - "It fails only if the destination lacks the referrers API"
explain: "`cosign copy` is deprecated and says so; `oras cp -r` copies the referrers."
```

```quiz
id: signed-what
question: "The pipeline signed `127.0.0.1:5000/status@sha256:f6bab195…`, the index. What does `cosign verify` say for the digest of the arm64 manifest inside it?"
options:
  - "Verified, because the index lists it"
  - text: "no signatures found: a signature covers one digest, and the arm64 manifest has its own"
    correct: true
  - "missing or incorrect annotation"
  - "It verifies only on an arm64 machine"
explain: "`--recursive` also signs each manifest the index lists."
```

```quiz
id: annotation-signed
question: "Could someone with write access to the registry change the signature's annotation from `release=1` to `release=2`?"
options:
  - "Yes, by editing the signature manifest's annotations"
  - text: "No: the annotation is inside the signed in-toto statement, so changing it breaks the signature"
    correct: true
  - "Yes, with `cosign sign -a release=2` without the private key"
  - "Only if the registry has the referrers API"
explain: "The manifest's own annotations are not signed, but cosign checks the ones in the statement."
```

```quiz
id: meta-not-tag
question: "Why does the pipeline sign the digest from meta.json instead of the digest that `status:1` points to?"
options:
  - "meta.json is faster to read"
  - text: "The tag could be pushed again between the build and the signature; meta.json records what this build pushed"
    correct: true
  - "The registry cannot resolve tags"
  - "cosign cannot sign a digest read from a registry"
explain: "A tag is a name that anyone with push access can move; a digest names content."
```

```mistakes
- **Signing a tag.** cosign signs whatever the tag points to at that moment, which may not be what you built.
- **Signing with the default configuration in a private network.** The signature is uploaded to a public log, with your image's name and digest.
- **Assuming a signed index means signed platforms.** A signature covers one digest; use `--recursive` for tools that verify a platform's manifest.
- **Verifying without `-a`.** Any signature from the key passes, including one made for another release of the same image.
- **Copying a release with `docker pull` and `docker push`.** They move one platform of it, under a new digest, with no signature and no attestations. Promote with `oras cp -r` ([[supply-chain-security]]).
- **Reaching for `cosign copy`.** It is deprecated, and it overwrites the signature's fallback tag with the image, so the destination verifies as unsigned - after exiting `0`.
- **Treating every verification failure alike.** `10` is "no signature", `1` is "a signature that did not pass". The second one is an incident; the first may just be an unpromoted image.
- **Not verifying in the registry promoted to.** Verifying the source proves nothing about the copy, and three of the four copying tools lose or break the signature while exiting `0`.
```

## Practice

```task
id: sign-release
title: Sign release 1
goal: |
  The button below brings back the swarm, the registry, the keys, the Dockerfile and the Bake file, and builds a fresh release 1, whose digest is in `~/lab/release/meta.json` and has no signature yet.

  - Sign that digest with `cosign.key`, the signing configuration `offline.json`, and the annotation **release=1**
hints:
  - "`jq -r '.status[\"containerimage.digest\"]' meta.json` prints the digest."
  - "`COSIGN_PASSWORD=lab-pass` gives cosign the key's password."
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  @include shared/build.sh
  cd /home/learner/lab/release && rm -f meta.json && VERSION=1 docker buildx bake --metadata-file meta.json >/dev/null 2>&1
checks:
  - name: meta.json has the digest that status:1 points to
    run: cd /home/learner/lab/release && [ "$(jq -r '.status["containerimage.digest"]' meta.json)" = "$(crane digest 127.0.0.1:5000/status:1)" ] && echo same
    expect: same
  - name: That digest verifies with cosign.pub and release=1
    run: cd /home/learner/lab/release && cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5000/status@$(jq -r '.status["containerimage.digest"]' meta.json) >/dev/null 2>&1 && echo verified
    expect: verified
  - name: Its signature is a Sigstore bundle whose subject is the release, listed under the fallback tag
    run: |-
      cd /home/learner/lab/release
      d=$(jq -r '.status["containerimage.digest"]' meta.json)
      sig=$(crane manifest 127.0.0.1:5000/status:sha256-${d#sha256:} | jq -r '.manifests[0].digest')
      crane manifest 127.0.0.1:5000/status@$sig | jq -c --arg d "$d" '[.artifactType, .subject.digest == $d]'
    expect: '["application/vnd.dev.sigstore.bundle.v0.3+json",true]'
  - name: The signature was made without a transparency log
    run: |-
      cd /home/learner/lab/release
      d=$(jq -r '.status["containerimage.digest"]' meta.json)
      for sig in $(crane manifest 127.0.0.1:5000/status:sha256-${d#sha256:} | jq -r '.manifests[].digest'); do
        crane blob 127.0.0.1:5000/status@$(crane manifest 127.0.0.1:5000/status@$sig | jq -r '.layers[0].digest') | jq '.verificationMaterial.tlogEntries // [] | length'
      done | sort -u
    expect: "0"
solution: |
  cd /home/learner/lab/release
  export COSIGN_PASSWORD=lab-pass
  digest=$(jq -r '.status["containerimage.digest"]' meta.json)
  cosign sign --yes --key cosign.key --signing-config offline.json -a release=1 127.0.0.1:5000/status@$digest
  cd /home/learner
```
