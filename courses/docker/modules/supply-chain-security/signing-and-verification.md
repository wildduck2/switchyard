---
id: signing-and-verification
title: Signing and verification
summary: "A digest says what an image is; a signature says who stands behind it. Sign images and attestations with cosign and a key pair, verify them before anything runs, and run exactly the digest you verified. Then verify an image signed keylessly by a CI workflow, sign and verify with Notation and a trust policy, and copy an image without leaving its signatures behind."
minutes: 20
objectives:
  - Sign an image by digest with cosign and a key pair, and verify it before running it
  - Sign an attestation, such as a VEX document, and verify it
  - Verify a keyless signature by the identity and issuer that made it
  - Sign with Notation and allow only the right signer with a trust policy
sources:
  - title: "Sigstore: signing containers"
    url: https://docs.sigstore.dev/cosign/signing/signing_with_containers/
  - title: "Sigstore: verifying signatures"
    url: https://docs.sigstore.dev/cosign/verifying/verify/
  - title: "Notary Project: trust store and trust policy"
    url: https://notaryproject.dev/docs/user-guides/how-to/manage-trust-policy/
resources:
  - title: cosign
    url: https://github.com/sigstore/cosign
    kind: tool
    note: "Sign and verify images and attestations, with keys or keylessly. The sandbox has version 3."
  - title: Notation
    url: https://github.com/notaryproject/notation
    kind: tool
    note: "The Notary Project's signer, with X.509 certificates, trust stores and trust policies."
  - title: "Sigstore policy-controller"
    url: https://docs.sigstore.dev/policy-controller/overview/
    kind: tool
    note: "Refuses unsigned images in a Kubernetes cluster; Kyverno and Ratify do the same."
---

## What a signature adds

A digest pins content: `alpine@sha256:…` is always the same bytes. It says nothing about who made them. Anyone who can push to a repository, including someone with a leaked token, can push an image under a tag you use, and your pipeline pulls it without a warning.

A signature binds a digest to a signer: a key you hold, or an identity such as *the release workflow of this repository*. Verifying it before a deployment answers the question the digest cannot: did the right people produce this exact image?

Docker itself checks no signatures. Docker Content Trust, its old signing system, is gone from Docker CLI 29, and `docker pull` and `docker run` take any image. Verification is a step you add: in the pipeline before a deployment, or in the cluster that runs the image.

## Signing with a key

cosign, from the Sigstore project, makes a key pair and signs with it:

```console
$ export COSIGN_PASSWORD=lab-pass
$ cosign generate-key-pair
Private key written to cosign.key
Public key written to cosign.pub
```

`cosign.key` is encrypted with the password, and `cosign.pub` is what verifiers get. Keep the private key in a secret store or a KMS (cosign takes `--key awskms://…`, `gcpkms://…`, `azurekms://…` and `hashivault://…` too), never next to the code.

By default cosign 3 also records every signature in Rekor, Sigstore's public transparency log. A key needs no log to be checked, and an image in a private registry has nothing to publish, so the sandbox signs with a signing configuration that lists no services:

```sh
cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json
digest=$(crane digest localhost:5000/lab/web:1)
cosign sign --yes --key cosign.key --signing-config offline.json -a stage=release localhost:5000/lab/web@$digest
```

- **Sign the digest.** Given a tag, cosign warns that it may sign a different image than you meant, and that support for tags will be removed. It signs the digest the tag points to at that moment, either way.
- **`-a key=value`** adds annotations to the signed payload, such as the stage or the build number, which a verifier can require.

The signature is a manifest of its own, with the image as its `subject`: a referrer, as [[registries-and-distribution]] showed with oras. Its one layer is a Sigstore bundle, `application/vnd.dev.sigstore.bundle.v0.3+json`, holding the signature and what verifying it needs. `registry:3` has no referrers API, so cosign lists it under the fallback tag `sha256-<digest>`. Signatures from cosign 2, or from cosign 3 with `--new-bundle-format=false`, use a tag of their own instead, `sha256-<digest>.sig`. `cosign tree IMAGE` lists what is attached.

## Verifying

```console
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true -a stage=release localhost:5000/lab/web:1
WARNING: Skipping tlog verification is an insecure practice that lacks transparency and auditability verification for the signature.

Verification for localhost:5000/lab/web:1 --
The following checks were performed on each of these signatures:
  - The cosign claims were validated
  - Existence of the claims in the transparency log was verified offline
  - The signatures were verified against the specified public key
[{"critical":{"identity":{"docker-reference":"localhost:5000/lab/web:1"},"image":{"docker-manifest-digest":"sha256:00203a2e…"},"type":"https://sigstore.dev/cosign/sign/v1"},"optional":{"stage":"release"}}]
```

The checks go to standard error and the signed payloads, as JSON, to standard output. `--insecure-ignore-tlog=true` accepts signatures that no log recorded (the list claims a log was checked offline; none was). Without it, cosign 3 wants a log entry and fails with `not enough verified log entries from transparency log: 0 < 1`. The other failures:

| Situation | cosign verify says |
| --- | --- |
| no signature at all | `no signatures found` |
| signed with another key | `accepted signatures do not match threshold, Found: 0, Expected 1` |
| signed, but without the required annotation | `missing or incorrect annotation` |
| the tag was moved to another image after signing | `no signatures found` |

A verified tag is only safe if the tag still points to the same digest when the image is pulled, and a tag can move between the two commands. Resolve the digest once, verify that, and run that:

```sh
digest=$(crane digest localhost:5000/lab/web:1)
cosign verify --key cosign.pub --insecure-ignore-tlog=true localhost:5000/lab/web@$digest >/dev/null &&
  docker run -d localhost:5000/lab/web@$digest
```

```quiz
id: tag-moves
question: "A deploy script runs `cosign verify --key release.pub app:1 && docker run app:1`. What can still go wrong?"
options:
  - "Nothing: the verification covers the run"
  - text: "The tag can be moved to another image between the two commands, and the run starts an image nobody verified"
    correct: true
  - "docker run verifies the signature again, and fails without the key"
  - "cosign verify pulls the image, so docker run uses a cached copy"
explain: "Resolve the digest first, verify `app@sha256:…` and run `app@sha256:…`: both commands then name the same bytes."
```

## Signing attestations

cosign also signs statements about an image, such as the VEX document from the last lesson:

```sh
cosign attest --yes --key cosign.key --signing-config offline.json --type openvex --predicate vex.json localhost:5000/lab/web@$digest
cosign verify-attestation --key cosign.pub --insecure-ignore-tlog=true --type openvex localhost:5000/lab/web@$digest | jq -r .payload | base64 -d | jq .predicate
```

`attest` wraps the document in an in-toto statement whose subject is the digest, signs it, and pushes it as another referrer. `--type` names the predicate: `openvex`, `spdxjson`, `cyclonedx`, `slsaprovenance`, `vuln`, or a URL of your own. `verify-attestation` checks the signature and prints the signed envelope, whose `payload` is base64. Asked for a type that is not there, it lists what it found:

```text
none of the attestations matched the predicate type: spdxjson, found: https://sigstore.dev/cosign/sign/v1,https://openvex.dev/ns
```

These differ from BuildKit's attestations in the first two lessons, which are unsigned and stored inside the image's own index. Signing a VEX document is what lets someone else trust the `not_affected` in it.

## Keyless signing

Keys have to be kept secret, rotated, and handed to every verifier. Keyless signing replaces the key with an identity:

```diagram keyless-signing
A CI job trades its OIDC token for a 10-minute certificate from Fulcio, signs with a key it throws away afterwards, and Rekor records the signature. A verifier checks the certificate's identity and issuer, and the log entry.
```

In GitHub Actions, the job needs `permissions: id-token: write`, and then `cosign sign --yes IMAGE@DIGEST` with no key. The certificate names the workflow that signed, `https://github.com/OWNER/REPO/.github/workflows/release.yaml@refs/heads/main`, and the issuer, `https://token.actions.githubusercontent.com`. The job throws the key away, the certificate expires ten minutes later, and Rekor's entry proves the signature was made while it was valid.

Verifying means naming the identity you expect. Chainguard signs its public images this way:

```console
$ cosign verify cgr.dev/chainguard/static:latest \
    --certificate-identity=https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main \
    --certificate-oidc-issuer=https://token.actions.githubusercontent.com | jq '.[0].optional | {Subject, githubWorkflowRepository, githubWorkflowSha}'
{
  "Subject": "https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main",
  "githubWorkflowRepository": "chainguard-images/images",
  "githubWorkflowSha": "0b74ddff6517d17bf2cc86102e5997dff00934a6"
}
```

- Without `--certificate-identity` (or `--certificate-identity-regexp`) cosign refuses to verify at all.
- With another identity it names what it found: `none of the expected identities matched what was in the certificate, got subjects [https://github.com/chainguard-images/images/…]`.
- A regular expression must be anchored and narrow. `--certificate-identity-regexp '.*'` with GitHub's issuer accepts anything any workflow in any GitHub repository has signed.
- Rekor is public. Signing keylessly from a laptop means logging in to an OIDC provider, and the certificate, with your email address in it, stays in the log for good.

```quiz
id: identity-regexp
question: "A policy verifies images with `--certificate-identity-regexp 'github.com/acme/'` and `--certificate-oidc-issuer https://token.actions.githubusercontent.com`. Which signature does it accept that it should not?"
options:
  - "None: only acme's workflows can get a certificate with acme in it"
  - text: "Any workflow in any acme repository, on any branch, and even another owner's workflow run on a branch named `github.com/acme/x`, since the pattern may match anywhere in the identity"
    correct: true
  - "One signed with a key instead of a certificate"
  - "One whose log entry is older than ten minutes"
explain: "Anchor the pattern and name the workflow and branch: `^https://github\\.com/acme/app/\\.github/workflows/release\\.yaml@refs/heads/main$`. Better still, pass the exact identity."
```

## Notation

The Notary Project's Notation signs with X.509 certificates, from your own certificate authority or a KMS plugin, and verifies against a **trust store** of CA certificates and a **trust policy** that says which signers are trusted for which repositories.

```console
$ notation cert generate-test --default lab.example
$ notation sign --insecure-registry localhost:5000/lab/web@sha256:7ceb5e27…
Successfully signed localhost:5000/lab/web@sha256:7ceb5e27…
$ notation verify --insecure-registry localhost:5000/lab/web@sha256:7ceb5e27…
Error: trust policy is not present.
```

`generate-test` makes a self-signed key and certificate for trying Notation out, adds the certificate to a trust store named `lab.example`, and makes it the default signing key. `--insecure-registry` means plain HTTP. Nothing verifies until a policy says what to trust:

```json
{
  "version": "1.0",
  "trustPolicies": [
    {
      "name": "lab-web",
      "registryScopes": ["localhost:5000/lab/web"],
      "signatureVerification": { "level": "strict" },
      "trustStores": ["ca:lab.example"],
      "trustedIdentities": ["x509.subject: C=US, ST=WA, L=Seattle, O=Notary, CN=lab.example"]
    }
  ]
}
```

- **`registryScopes`** are the repositories the policy covers. An image in any other repository is refused: `has no applicable trust policy statement`.
- **`trustStores`** hold the CAs a signing certificate must chain to.
- **`trustedIdentities`** narrow that to the subjects of the signing certificates. `"*"` trusts every certificate the stores' CAs have ever issued.
- **`level`** is `strict` to enforce every check. `permissive` only logs an expired or revoked certificate, `audit` enforces nothing but the signature's integrity and logs the rest, and `skip` checks nothing.

`notation policy import policy.json` installs it, and `notation verify` then prints `Successfully verified signature`. Notation's signatures are referrers too, of type `application/vnd.cncf.notary.signature`, in the same fallback tag as cosign's; `oras discover` lists both kinds.

## Keeping signatures with the image

Signatures are separate manifests in the repository the image was signed in. Copying the image alone leaves them behind:

- `docker buildx imagetools create -t localhost:5000/prod/web:1 localhost:5000/lab/web@$digest`, then verifying the copy: `no signatures found`.
- `oras cp -r` copies the image and its referrers, and the copy verifies.

`cosign copy` is deprecated in cosign 3 and suggests `oras cp -r` itself. The same goes for pulling and pushing with Docker, which moves the image and nothing attached to it.

```quiz
id: copy-signature
question: "An image is signed in `ci.example.com/app` and promoted to `prod.example.com/app` with `docker buildx imagetools create`. Verifying it in prod fails with `no signatures found`. Why?"
options:
  - "The copy has a different digest"
  - "The public key only works for one registry"
  - text: "The signature is a referrer stored next to the image in the CI registry, and the copy did not bring it"
    correct: true
  - "cosign cannot verify images in more than one registry"
explain: "The digest is the same; the signature is simply not there. Copy with `oras cp -r`, or sign again after promotion."
```

```command
id: verify-annotated
question: "Verify `localhost:5000/lab/web:1` with the public key `release.pub`, accepting only signatures annotated `stage=release`. The image was signed without a transparency log."
accept:
  - cosign verify --key release.pub --insecure-ignore-tlog=true -a stage=release localhost:5000/lab/web:1
  - cosign verify --key release.pub -a stage=release --insecure-ignore-tlog=true localhost:5000/lab/web:1
  - cosign verify --insecure-ignore-tlog=true --key release.pub -a stage=release localhost:5000/lab/web:1
  - cosign verify --key release.pub --private-infrastructure -a stage=release localhost:5000/lab/web:1
pattern: '^cosign verify(?=.* --key(=| )release\.pub( |$))(?=.* (-a|--annotations)(=| )stage=release( |$))(?=.* (--insecure-ignore-tlog|--private-infrastructure)(=true)?( |$))( (--key(=| )release\.pub|(-a|--annotations)(=| )stage=release|--insecure-ignore-tlog(=true)?|--private-infrastructure(=true)?))+ localhost:5000/lab/web:1$'
```

```mistakes
- **Verifying a tag and running it later.** Verify the digest and run the same digest.
- **Signing a tag.** cosign signs whatever the tag points to right then; pass the digest you built.
- **A private key in the repository.** Use a secret store or a KMS key, or sign keylessly in CI.
- **An unanchored identity pattern.** Name the exact workflow and branch.
- **`trustedIdentities: ["*"]` and `registryScopes: ["*"]`.** Fine for a first try, far too wide for production.
- **Copying images without their referrers.** Use `oras cp -r`, or sign again where the image lands.
- **Expecting Docker to check signatures.** Nothing verifies unless a pipeline or cluster policy does.
```

## Practice

```task
id: sign-release
title: Sign a release, and its VEX
goal: |
  The button below starts `registry:3`, pushes `localhost:5000/lab/web:1`, and writes `vex.json` in `/root/lab/sign`. There:

  - make a cosign key pair, with `lab-pass` as the private key's password
  - sign the image **by digest**, with the annotation `stage=release`, and no transparency log
  - attest `vex.json` to the same digest as an OpenVEX attestation
setup: |
  mkdir -p /root/lab/sign && cd /root/lab/sign
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
  printf 'FROM alpine:3.22\nCMD ["echo", "release 1"]\n' > Dockerfile
  docker build -q -t localhost:5000/lab/web:1 --push . >/dev/null
  [ -f vex.json ] || cat > vex.json <<'EOF'
  {
    "@context": "https://openvex.dev/ns/v0.2.0",
    "@id": "https://example.com/vex/web-1",
    "author": "Platform team <platform@example.com>",
    "timestamp": "2026-09-28T12:00:00Z",
    "version": 1,
    "statements": [
      {
        "vulnerability": { "name": "CVE-2024-6119" },
        "products": [{ "@id": "pkg:apk/alpine/libssl3" }],
        "status": "not_affected",
        "justification": "vulnerable_code_not_in_execute_path",
        "impact_statement": "TLS is terminated by the proxy; this image makes no outgoing TLS connections"
      }
    ]
  }
  EOF
hints:
  - "`COSIGN_PASSWORD` gives cosign the password without asking."
  - "`crane digest localhost:5000/lab/web:1` prints the digest."
  - "A signing config without services: `cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json`, then `--signing-config offline.json`."
checks:
  - name: cosign.key is an encrypted private key
    run: head -1 /root/lab/sign/cosign.key
    expect: "-----BEGIN ENCRYPTED SIGSTORE PRIVATE KEY-----"
  - name: The image verifies with cosign.pub and stage=release
    run: cosign verify --key /root/lab/sign/cosign.pub --insecure-ignore-tlog=true -a stage=release localhost:5000/lab/web:1 >/dev/null 2>&1 && echo verified
    expect: verified
  - name: The signed OpenVEX attestation says not_affected
    run: cosign verify-attestation --key /root/lab/sign/cosign.pub --insecure-ignore-tlog=true --type openvex localhost:5000/lab/web:1 2>/dev/null | head -1 | jq -r .payload | base64 -d | jq -r '.predicate.statements[0].status'
    expect: not_affected
solution: |
  cd /root/lab/sign
  export COSIGN_PASSWORD=lab-pass
  cosign generate-key-pair
  cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json
  digest=$(crane digest localhost:5000/lab/web:1)
  cosign sign --yes --key cosign.key --signing-config offline.json -a stage=release localhost:5000/lab/web@$digest
  cosign attest --yes --key cosign.key --signing-config offline.json --type openvex --predicate vex.json localhost:5000/lab/web@$digest
  cd /root
```

```exercise
id: verify-then-run
title: Run only what verifies
prompt: |
  Write `deploy.sh`, run as `sh deploy.sh IMAGE`. It must start a container named `web` from IMAGE only when a signature on it verifies against `/root/lab/sign/release.pub`, and otherwise fail without starting anything. It must run the **digest it verified**, so that a tag moved in between cannot slip in another image. The signatures were made without a transparency log.

  The checker has pushed three images: `localhost:5000/lab/app:1`, signed with the release key; `:2`, unsigned; and `:3`, signed with another key.
file: /root/lab/sign/deploy.sh
lang: shell
starter: |
  #!/bin/sh
  # starts the container web from IMAGE, if it is signed with the release key
  set -e
  image=$1
  docker run -d --name web "$image"
lint:
  - name: The script verifies with cosign
    match: 'cosign\s+verify'
before: |
  mkdir -p /root/lab/sign/app && cd /root/lab/sign/app
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
  if [ ! -f /root/lab/sign/release.pub ]; then
    export COSIGN_PASSWORD=lab-pass
    cosign generate-key-pair --output-key-prefix /root/lab/sign/release >/dev/null 2>&1
    cosign generate-key-pair --output-key-prefix rogue >/dev/null 2>&1
    cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json
    for n in 1 2 3; do
      printf 'FROM alpine:3.22\nLABEL build=%s\nCMD ["sleep", "infinity"]\n' $n > Dockerfile
      docker build -q -t localhost:5000/lab/app:$n --push . >/dev/null
    done
    cosign sign -y --key /root/lab/sign/release.key --signing-config offline.json localhost:5000/lab/app@$(crane digest localhost:5000/lab/app:1) >/dev/null 2>&1
    cosign sign -y --key rogue.key --signing-config offline.json localhost:5000/lab/app@$(crane digest localhost:5000/lab/app:3) >/dev/null 2>&1
  fi
  docker rm -f -v web >/dev/null 2>&1 || true
checks:
  - name: The unsigned image is refused
    run: docker rm -f -v web >/dev/null 2>&1; if sh /root/lab/sign/deploy.sh localhost:5000/lab/app:2 >/dev/null 2>&1; then echo started; elif docker inspect web >/dev/null 2>&1; then echo "failed, but created web"; else echo refused; fi
    expect: refused
  - name: The image signed with another key is refused
    run: docker rm -f -v web >/dev/null 2>&1; if sh /root/lab/sign/deploy.sh localhost:5000/lab/app:3 >/dev/null 2>&1; then echo started; elif docker inspect web >/dev/null 2>&1; then echo "failed, but created web"; else echo refused; fi
    expect: refused
  - name: The signed image runs
    run: docker rm -f -v web >/dev/null 2>&1; sh /root/lab/sign/deploy.sh localhost:5000/lab/app:1 >/dev/null 2>&1; docker inspect web --format '{{.State.Running}}'
    expect: "true"
  - name: It runs by the digest that was verified
    run: '[ "$(docker inspect web --format "{{.Config.Image}}")" = "localhost:5000/lab/app@$(crane digest localhost:5000/lab/app:1)" ] && echo "by digest" || docker inspect web --format "{{.Config.Image}}"'
    expect: by digest
solution: |
  #!/bin/sh
  # starts the container web from IMAGE, if it is signed with the release key
  set -e
  image=$1
  digest=$(crane digest "$image")
  ref="${image%:*}@$digest"
  cosign verify --key /root/lab/sign/release.pub --insecure-ignore-tlog=true "$ref" >/dev/null
  docker run -d --name web "$ref"
```

```exercise
id: notation-policy
title: Trust one signer, for one repository
prompt: |
  Notation is set up with two signing keys, `lab.example` and `rogue.example`, and **both** certificates are in the trust store `lab.example`. `localhost:5000/lab/api:1` is signed by `lab.example`, `localhost:5000/lab/api:2` by `rogue.example`, and `localhost:5000/other/api:1` is a copy of `lab/api:1` with its signature.

  The starter is the quickstart's policy, which trusts everything. Change it so that only `lab/api:1` verifies: images in `localhost:5000/lab/api`, signed by the certificate whose subject is `C=US, ST=WA, L=Seattle, O=Notary, CN=lab.example`, with strict verification. The checker imports your file with `notation policy import --force`.
file: /root/lab/sign/trustpolicy.json
lang: json
starter: |
  {
    "version": "1.0",
    "trustPolicies": [
      {
        "name": "everything",
        "registryScopes": ["*"],
        "signatureVerification": { "level": "strict" },
        "trustStores": ["ca:lab.example"],
        "trustedIdentities": ["*"]
      }
    ]
  }
lint:
  - name: No wildcard identity
    not: '"trustedIdentities"\s*:\s*\[\s*"\*"'
before: |
  mkdir -p /root/lab/sign/notation && cd /root/lab/sign/notation
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
  if ! notation key ls 2>/dev/null | grep -q rogue.example; then
    notation cert generate-test --default lab.example >/dev/null
    notation cert generate-test rogue.example >/dev/null
    notation cert add --type ca --store lab.example /root/.config/notation/localkeys/rogue.example.crt >/dev/null
    for n in 1 2; do
      printf 'FROM alpine:3.22\nLABEL build=%s\n' $n > Dockerfile
      docker build -q -t localhost:5000/lab/api:$n --push . >/dev/null
    done
    notation sign --insecure-registry localhost:5000/lab/api@$(crane digest localhost:5000/lab/api:1) >/dev/null
    notation sign --insecure-registry --key rogue.example localhost:5000/lab/api@$(crane digest localhost:5000/lab/api:2) >/dev/null
    oras cp -r --from-plain-http --to-plain-http localhost:5000/lab/api:1 localhost:5000/other/api:1 >/dev/null
  fi
checks:
  - name: The policy imports
    run: notation policy import --force /root/lab/sign/trustpolicy.json >/dev/null 2>&1 && echo imported
    expect: imported
  - name: lab/api:1, signed by lab.example, verifies
    run: notation verify --insecure-registry localhost:5000/lab/api@$(crane digest localhost:5000/lab/api:1) >/dev/null 2>&1 && echo verified || echo refused
    expect: verified
  - name: lab/api:2, signed by rogue.example, is refused
    run: notation verify --insecure-registry localhost:5000/lab/api@$(crane digest localhost:5000/lab/api:2) >/dev/null 2>&1 && echo verified || echo refused
    expect: refused
  - name: The copy in other/api is outside the policy
    run: notation verify --insecure-registry localhost:5000/other/api@$(crane digest localhost:5000/other/api:1) >/dev/null 2>&1 && echo verified || echo refused
    expect: refused
solution: |
  {
    "version": "1.0",
    "trustPolicies": [
      {
        "name": "lab-api",
        "registryScopes": ["localhost:5000/lab/api"],
        "signatureVerification": { "level": "strict" },
        "trustStores": ["ca:lab.example"],
        "trustedIdentities": ["x509.subject: C=US, ST=WA, L=Seattle, O=Notary, CN=lab.example"]
      }
    ]
  }
```

```task
id: keyless-commit
title: Who built it, and from which commit
goal: |
  Verify `cgr.dev/chainguard/static:latest` keylessly, accepting only a signature from the `release.yaml` workflow of the `chainguard-images/images` repository, on its `main` branch, issued by GitHub Actions. Then write the commit that the signing workflow ran at to `/root/lab/sign/commit.txt`, 40 hexadecimal characters and nothing else.

  This needs the internet: cosign asks Chainguard's registry for the signature and Sigstore for its trusted root.
hints:
  - "The identity is `https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main`."
  - "The certificate's fields are in `.[0].optional` of cosign verify's output."
checks:
  - name: commit.txt holds the commit of a verified signature
    run: c=$(cat /root/lab/sign/commit.txt 2>/dev/null); [ -n "$c" ] && cosign verify cgr.dev/chainguard/static:latest --certificate-identity=https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main --certificate-oidc-issuer=https://token.actions.githubusercontent.com 2>/dev/null | jq -r '.[].optional.githubWorkflowSha' | grep -qxF "$c" && echo matches
    expect: matches
solution: |
  mkdir -p /root/lab/sign
  cosign verify cgr.dev/chainguard/static:latest --certificate-identity=https://github.com/chainguard-images/images/.github/workflows/release.yaml@refs/heads/main --certificate-oidc-issuer=https://token.actions.githubusercontent.com | jq -r '.[0].optional.githubWorkflowSha' > /root/lab/sign/commit.txt
  cat /root/lab/sign/commit.txt
```
