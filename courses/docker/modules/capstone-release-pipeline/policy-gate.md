---
id: policy-gate
title: The policy gate
summary: "A swarm runs any image it is given, so the pipeline decides what may be deployed. Write gate.sh, which refuses an image that is not pinned by digest, not signed with the team's key, has no SBOM, or has fixable HIGH or CRITICAL vulnerabilities on any of its platforms, and run it against a release and four images that must not pass."
minutes: 16
objectives:
  - Order a release policy's rules from the cheapest check to the costliest
  - Refuse an image whose signature was made with another key, even when its bytes are the release's
  - Read an image's SBOM field in both of its shapes, one platform or several
  - Scan every platform of an index from the registry, with the database downloaded beforehand
sources:
  - title: "Trivy: container image scanning"
    url: https://trivy.dev/docs/v0.74/guide/target/container_image/
  - title: "Trivy: vulnerability database"
    url: https://trivy.dev/docs/v0.74/guide/configuration/db/
  - title: "docker buildx imagetools inspect"
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/
resources:
  - title: "Sigstore policy-controller"
    url: https://docs.sigstore.dev/policy-controller/overview/
    kind: tool
    note: "The same rules enforced by a Kubernetes cluster, for every Pod it admits."
  - title: "POSIX shell: case and compound commands"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html#tag_19_09_04
    kind: spec
    note: "The case patterns and the { …; } groups gate.sh uses."
---

## What the gate decides

Nothing in a swarm checks an image before it runs: `docker stack deploy` takes any reference, and every node pulls it. Kubernetes can refuse a Pod at admission, with Kyverno or Sigstore's policy-controller; a swarm has no such step. So the pipeline refuses, before the deploy, with a script that exits `0` only for a release that may run.

The brief gives four rules. The gate checks them in order, from the cheapest to the costliest, and stops at the first that fails, saying which:

| Rule | Checks | Costs |
| --- | --- | --- |
| pinned by digest | the text of the reference | nothing |
| signed with the team's key | one signature lookup in the registry | a request or two |
| has an SBOM | the index and its attestation manifests | a few requests |
| no fixable HIGH or CRITICAL vulnerability, on any platform | a Trivy scan of each platform | the image's layers, and a database of 1.4 GB |

Each rule stops a different mistake:

- **Digest.** What the gate checks must be what the swarm runs. A tag can be pushed again between the check and the deploy; a digest cannot change.
- **Signature.** Only the pipeline that holds `cosign.key` made this image. A signature by anybody else, or none, means it did not come from the team's pipeline.
- **SBOM.** The release says what is in it, so that when an advisory is published next month, the team can find out in a minute whether release 1 is affected. The team's Bake file always adds one, so its absence also means the image was built some other way.
- **Vulnerabilities.** No known, fixable HIGH or CRITICAL vulnerability on any platform the release runs on. A vulnerability with no fix yet does not block a release, since a rebuild cannot remove it; it is triaged instead, as in [[supply-chain-security]].

## The script

```sh title="gate.sh"
#!/bin/sh
# gate.sh IMAGE@DIGEST: exits 0 only for a release that may be deployed
ref=$1
key=/home/learner/lab/release/cosign.pub
case $ref in
  *@sha256:*) ;;
  *) echo "refused: $ref is not pinned by digest"; exit 1 ;;
esac
cosign verify --key "$key" --insecure-ignore-tlog=true "$ref" >/dev/null 2>&1 ||
  { echo "refused: $ref has no signature from $key"; exit 1; }
[ "$(docker buildx imagetools inspect "$ref" --format '{{json .SBOM}}' | jq 'length')" -gt 0 ] 2>/dev/null ||
  { echo "refused: $ref has no SBOM"; exit 1; }
for platform in $(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}' |
    jq -r '.manifests[] | select(.platform.os != "unknown") | .platform.os + "/" + .platform.architecture'); do
  trivy image -q --skip-db-update --image-src remote --platform "$platform" --scanners vuln \
      --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$ref" >/dev/null 2>&1 ||
    { echo "refused: $ref has fixable HIGH or CRITICAL vulnerabilities on $platform"; exit 1; }
done
echo "passed: $ref"
```

It is a POSIX shell script: the nodes' `/bin/sh` is BusyBox, and a CI runner's is often dash, so it uses no Bash features.

### The reference and the key

- **`ref=$1`** takes the first argument, the image to check.
- **`key=/home/learner/lab/release/cosign.pub`** is an absolute path, so the gate works from any directory.

### Pinned by digest

```sh
case $ref in
  *@sha256:*) ;;
  *) echo "refused: $ref is not pinned by digest"; exit 1 ;;
esac
```

`case` compares `$ref` with each pattern in turn, and runs the commands of the first that matches, up to `;;`. The patterns are shell globs: `*@sha256:*` matches any reference containing `@sha256:`, and does nothing; `*` matches everything else, prints the refusal and exits with `1`.

### Signed with the team's key

```sh
cosign verify --key "$key" --insecure-ignore-tlog=true "$ref" >/dev/null 2>&1 ||
  { echo "refused: $ref has no signature from $key"; exit 1; }
```

- `cosign verify` is the verification from the last lesson, without `-a`: the gate accepts any release the team signed. A gate for production could require `-a stage=approved` or similar.
- `>/dev/null 2>&1` discards cosign's output and its warning: only the exit code matters.
- `||` runs the right side when the left side fails. `{ …; }` groups the two commands, so that both run; the `;` before `}` is required.

### Has an SBOM

```sh
[ "$(docker buildx imagetools inspect "$ref" --format '{{json .SBOM}}' | jq 'length')" -gt 0 ] 2>/dev/null ||
  { echo "refused: $ref has no SBOM"; exit 1; }
```

`{{json .SBOM}}` has two shapes, and `jq 'length'` counts right in both:

```console runnable
$ for r in status old nosbom; do echo "$r $(docker buildx imagetools inspect 127.0.0.1:5000/$r:1 --format '{{json .SBOM}}' | jq -c 'keys') $(docker buildx imagetools inspect 127.0.0.1:5000/$r:1 --format '{{json .SBOM}}' | jq length)"; done
status ["linux/amd64","linux/arm64"] 2
old ["SPDX"] 1
nosbom [] 0
```

- For an index of **several platforms**, it is a map with one entry per platform: `length` is the number of platforms with an SBOM.
- For an index of **one platform**, it is that platform's SBOM itself, with its format as the key, `SPDX`: `length` is `1`.
- With **no SBOM**, it is `{}`: `length` is `0`. Provenance alone does not count; an image with only a provenance attestation also gives `{}`.

`[ … -gt 0 ]` compares numbers. If imagetools fails, for an image that does not exist, jq prints nothing, and `[` complains `integer expression expected`; `2>/dev/null` hides that, and the test fails, so the image is refused.

### No fixable vulnerabilities, on any platform

```sh
for platform in $(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}' |
    jq -r '.manifests[] | select(.platform.os != "unknown") | .platform.os + "/" + .platform.architecture'); do
```

`{{json .Manifest}}` is the index. The loop takes each manifest's platform, leaves out the attestation manifests, whose platform is `unknown/unknown`, and writes `os/architecture`:

```console runnable
$ for r in status old; do echo "$r: $(docker buildx imagetools inspect 127.0.0.1:5000/$r:1 --format '{{json .Manifest}}' | jq -r '.manifests[] | select(.platform.os != "unknown") | .platform.os + "/" + .platform.architecture' | tr '\n' ' ')"; done
status: linux/amd64 linux/arm64
old: linux/arm64
```

A pipe that ends a line continues on the next, so the `jq` can be on its own line.

```sh
  trivy image -q --skip-db-update --image-src remote --platform "$platform" --scanners vuln \
      --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$ref" >/dev/null 2>&1 ||
```

| Flag | Does |
| --- | --- |
| `-q` | prints no log lines |
| `--skip-db-update` | uses the database already downloaded, and never downloads during a gate |
| `--image-src remote` | reads the image from the registry. Without it, Trivy first asks the local Docker Engine, which may hold an image of the same name that is not what the registry has |
| `--platform "$platform"` | picks that platform's manifest from the index. Given an index, Trivy otherwise picks `linux/amd64`, and fails on an image that has no amd64 manifest |
| `--scanners vuln` | only vulnerabilities; `trivy image` also scans for secrets by default |
| `--severity HIGH,CRITICAL` | reports only these two severities |
| `--ignore-unfixed` | leaves out vulnerabilities that have no fixed version |
| `--exit-code 1` | exits with `1` when anything is left to report; without it, Trivy exits `0` whatever it finds |

The loop stops at the first platform with a finding, and the refusal names it. Only when every platform passes does the script reach `echo "passed: $ref"`, and exit with the `0` of that `echo`.

## Running it

Four images in the registry must be refused, and release 1 must pass. The button of the practice below pushes them:

| Image | Built as | Must be refused for |
| --- | --- | --- |
| `status:1` by tag | release 1 | not being pinned |
| `unsigned:1` | BusyBox, with an SBOM, never signed | no signature |
| `forged:1` | release 1 copied with `crane copy` to another repository, and signed there with another key | no signature from the team's key |
| `nosbom:1` | BusyBox, signed, built with `--sbom=false --provenance=false` | no SBOM |
| `old:1` | Alpine 3.19.0, signed, with an SBOM | fixable vulnerabilities |

```console runnable
$ cd /home/learner/lab/release
$ d1=$(crane digest 127.0.0.1:5000/status:1)
$ ./gate.sh 127.0.0.1:5000/status:1; echo "exit $?"
refused: 127.0.0.1:5000/status:1 is not pinned by digest
exit 1
$ ./gate.sh 127.0.0.1:5000/unsigned@$(crane digest 127.0.0.1:5000/unsigned:1); echo "exit $?"
refused: 127.0.0.1:5000/unsigned@sha256:9570fb9d24312b82dd2ea6cb2243723ccfccfad9ad3e281463e761899eff6250 has no signature from /home/learner/lab/release/cosign.pub
exit 1
$ ./gate.sh 127.0.0.1:5000/forged@$d1; echo "exit $?"
refused: 127.0.0.1:5000/forged@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550 has no signature from /home/learner/lab/release/cosign.pub
exit 1
$ ./gate.sh 127.0.0.1:5000/nosbom@$(crane digest 127.0.0.1:5000/nosbom:1); echo "exit $?"
refused: 127.0.0.1:5000/nosbom@sha256:f029a03a5d1b7548464a6cdfbad935de8d4e50688b8e5b9feac093d2351bb30c has no SBOM
exit 1
$ ./gate.sh 127.0.0.1:5000/old@$(crane digest 127.0.0.1:5000/old:1); echo "exit $?"
refused: 127.0.0.1:5000/old@sha256:78d2f46320f92438cfd268761071fb695b0731be06a71eebabf931f4761a434e has fixable HIGH or CRITICAL vulnerabilities on linux/arm64
exit 1
$ ./gate.sh 127.0.0.1:5000/status@$d1; echo "exit $?"
passed: 127.0.0.1:5000/status@sha256:f6bab195f0b80dcdc44b092f3cce92051be61a0e1bd68909c2acc0c5eb58d550
exit 0
```

`crane digest` prints the digest a tag points to, which is how an operator turns a tag into a pinned reference; a pipeline takes it from `meta.json` instead.

### Why forged is refused

`forged@sha256:f6bab195…` has the **same digest** as release 1: the same bytes, SBOM and provenance included. It even has a signature. cosign says what is wrong with it:

```console runnable
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true 127.0.0.1:5000/forged@$d1
WARNING: Skipping tlog verification is an insecure practice that lacks transparency and auditability verification for the signature.
Error: no matching attestations: failed to verify signature: could not verify envelope: accepted signatures do not match threshold, Found: 0, Expected 1
error during command execution: no matching attestations: failed to verify signature: could not verify envelope: accepted signatures do not match threshold, Found: 0, Expected 1
```

- cosign looked for signatures **in the `forged` repository**, under its fallback tag, and found the one made with the other key.
- **`accepted signatures do not match threshold, Found: 0, Expected 1`**: it needed one signature that `cosign.pub` accepts, and found none.

The team's signature of this digest is in the `status` repository. A signature belongs to a digest **in a repository**: copying an image to another repository without its signatures leaves them behind, which is why a promotion copies them too, with `oras cp -r` or `cosign copy`.

And for an image with no signature at all:

```console runnable
$ cosign verify --key cosign.pub --insecure-ignore-tlog=true 127.0.0.1:5000/unsigned@$(crane digest 127.0.0.1:5000/unsigned:1)
WARNING: Skipping tlog verification is an insecure practice that lacks transparency and auditability verification for the signature.
Error: no signatures found
error during command execution: no signatures found
```

### What Trivy saw

For release 1, Trivy found the Go binary and its standard library, with nothing to report:

```console runnable
$ trivy image -q --skip-db-update --image-src remote --platform linux/arm64 --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed 127.0.0.1:5000/status@$d1

Report Summary

┌────────┬──────────┬─────────────────┐
│ Target │   Type   │ Vulnerabilities │
├────────┼──────────┼─────────────────┤
│ status │ gobinary │        0        │
└────────┴──────────┴─────────────────┘
Legend:
- '-': Not scanned
- '0': Clean (no security findings detected)
```

- **`Target: status`** is the file `/status`; **`gobinary`** says Trivy read the Go build information in it: the module and the Go version, the same as the SBOM's `stdlib go1.27.1`.
- **`0`** means scanned and clean. `-` would mean not scanned: a scratch image has no OS packages, so there is no OS line at all.

For `old`, Alpine 3.19.0's packages:

```console runnable
$ trivy image -q --skip-db-update --image-src remote --platform linux/arm64 --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed 127.0.0.1:5000/old@$(crane digest 127.0.0.1:5000/old:1)
…
127.0.0.1:5000/old@sha256:78d2f46320f92438cfd268761071fb695b0731be06a71eebabf931f4761a434e (alpine 3.19.0)
==========================================================================================================
Total: 6 (HIGH: 6, CRITICAL: 0)

┌────────────┬────────────────┬──────────┬────────┬──────────────────────┬──────────────────────┬──────────────────────────────────────────────────────────┐
│  Library   │ Vulnerability  │ Severity │ Status │  Installed Version   │    Fixed Version     │                          Title                           │
├────────────┼────────────────┼──────────┼────────┼──────────────────────┼──────────────────────┼──────────────────────────────────────────────────────────┤
│ libcrypto3 │ CVE-2024-6119  │ HIGH     │ fixed  │ 3.1.4-r2             │ 3.1.7-r0             │ openssl: Possible denial of service in X.509 name checks │
│            │                │          │        │                      │                      │ https://avd.aquasec.com/nvd/cve-2024-6119                │
├────────────┤                │          │        │                      │                      │                                                          │
│ libssl3    │                │          │        │                      │                      │                                                          │
│            │                │          │        │                      │                      │                                                          │
├────────────┼────────────────┤          │        ├──────────────────────┼──────────────────────┼──────────────────────────────────────────────────────────┤
│ musl       │ CVE-2025-26519 │          │        │ 1.2.4_git20230717-r4 │ 1.2.4_git20230717-r5 │ musl libc 0.9.13 through 1.2.5 before 1.2.6 has an       │
│            │                │          │        │                      │                      │ out-of-bounds write ......                               │
│            │                │          │        │                      │                      │ https://avd.aquasec.com/nvd/cve-2025-26519               │
│            ├────────────────┤          │        │                      ├──────────────────────┼──────────────────────────────────────────────────────────┤
│            │ CVE-2026-40200 │          │        │                      │ 1.2.4_git20230717-r6 │ musl: musl libc: Arbitrary code execution and denial of  │
│            │                │          │        │                      │                      │ service via stack-based...                               │
│            │                │          │        │                      │                      │ https://avd.aquasec.com/nvd/cve-2026-40200               │
├────────────┼────────────────┤          │        │                      ├──────────────────────┼──────────────────────────────────────────────────────────┤
│ musl-utils │ CVE-2025-26519 │          │        │                      │ 1.2.4_git20230717-r5 │ musl libc 0.9.13 through 1.2.5 before 1.2.6 has an       │
│            │                │          │        │                      │                      │ out-of-bounds write ......                               │
│            │                │          │        │                      │                      │ https://avd.aquasec.com/nvd/cve-2025-26519               │
│            ├────────────────┤          │        │                      ├──────────────────────┼──────────────────────────────────────────────────────────┤
│            │ CVE-2026-40200 │          │        │                      │ 1.2.4_git20230717-r6 │ musl: musl libc: Arbitrary code execution and denial of  │
│            │                │          │        │                      │                      │ service via stack-based...                               │
│            │                │          │        │                      │                      │ https://avd.aquasec.com/nvd/cve-2026-40200               │
└────────────┴────────────────┴──────────┴────────┴──────────────────────┴──────────────────────┴──────────────────────────────────────────────────────────┘
```

Three CVEs, six findings, every one of them fixed upstream: the gate refuses it. The count is six because Trivy reports a vulnerability once per affected package, and both CVE-2025-26519 and CVE-2026-40200 are in `musl`, which Alpine ships as `musl` and `musl-utils`. `--ignore-unfixed` is what makes the list actionable: every row here names a `Fixed Version`, so rebuilding on a current Alpine clears all six, and a finding with nothing to upgrade to would not have stopped the release.

## The database

`--skip-db-update` needs a database already there. The pipeline downloads it in a step of its own, before any gate runs:

```console runnable
$ trivy image -q --download-db-only
$ trivy --version
Version: 0.74.0
Vulnerability DB:
  Version: 2
  UpdatedAt: 2026-09-28 13:05:44.359328237 +0000 UTC
  NextUpdate: 2026-09-29 13:05:44.359328057 +0000 UTC
  DownloadedAt: 2026-09-28 19:07:47.298829388 +0000 UTC
```

- **`--download-db-only`** downloads the database into `~/.cache/trivy/db`, and scans nothing. The database is an OCI artifact: Trivy tries `mirror.gcr.io/aquasec/trivy-db:2` first and `ghcr.io/aquasecurity/trivy-db:2` next, and `--db-repository` names another, such as a mirror in your own registry. It downloads only when the copy there is past its `NextUpdate`; otherwise it returns at once.
- **`UpdatedAt`** is when Aqua built this copy of the database, and **`NextUpdate`** when Trivy will consider it out of date and download a newer one.
- The database is **1.4 GB** once unpacked, in `~/.cache/trivy/db/trivy.db`. A CI pipeline caches that directory between runs, as [[ci-cd]] did.

Downloading first keeps every scan of a gate on the same database, and a gate never waits on a download or fails because a registry is slow.

The same release can pass today and be refused next week, with no change to it: a new advisory lands in the database. That is the gate working. The fix is a new release, rebuilt from a newer base image or a newer Go, which Lesson 6 ships.

```quiz
id: gate-order
question: "Why does the gate check the digest and the signature before it scans?"
options:
  - "Trivy cannot scan an unsigned image"
  - text: "They are the cheapest checks, and a scan of an image that is not pinned or not the team's is wasted work"
    correct: true
  - "The signature check downloads the vulnerability database"
  - "cosign must run before Trivy on the same image"
explain: "A pinned, signed reference is also what makes the scan meaningful: the digest scanned is the digest deployed."
```

```quiz
id: forged-refused
question: "`forged@sha256:f6bab195…` has the same digest as release 1 and carries a signature. Why does the gate refuse it?"
options:
  - "Its SBOM differs from release 1's"
  - text: "cosign looks for signatures in the forged repository, where the only one was made with a key that cosign.pub does not accept"
    correct: true
  - "Its digest was changed by crane copy"
  - "The gate refuses any repository other than status"
explain: "The team's signature is stored beside the digest in the status repository. Copying an image does not copy it."
```

```quiz
id: image-src-remote
question: "What does `--image-src remote` protect the gate from?"
options:
  - "Scanning too many layers"
  - text: "Scanning an image in the local Engine that has the same name but is not what the registry holds"
    correct: true
  - "Downloading the database"
  - "Scanning attestation manifests"
explain: "The swarm pulls from the registry, so the gate scans what the registry has."
```

```command
id: trivy-db-only
question: "Download Trivy's vulnerability database without scanning anything, printing no log lines."
accept:
  - trivy image -q --download-db-only
  - trivy image --download-db-only -q
  - trivy image --quiet --download-db-only
  - trivy image --download-db-only --quiet
pattern: '^trivy image ((-q|--quiet) --download-db-only|--download-db-only (-q|--quiet))$'
explain: "A later scan with `--skip-db-update` uses it."
```

```mistakes
- **A gate that accepts a tag.** The tag can move after the check, and the swarm runs something that was never checked.
- **Checking that a signature exists, rather than verifying it with the key.** `forged:1` has a signature too.
- **`trivy image` without `--exit-code 1`.** It exits `0` whatever it finds, and every release passes.
- **Scanning one platform of a multi-platform release.** The other platform's packages may differ, and its nodes run what nobody scanned.
- **Letting Trivy read the local Engine.** An image of the same name in the Engine may not be what the registry holds.
- **Downloading the database inside the gate.** Scans in one run can see different databases, and a slow download fails a deploy.
```

## Practice

```task
id: write-gate
title: Write the gate
goal: |
  The button below brings back release 1, signed, pushes the four images of this lesson, removes `gate.sh`, and downloads Trivy's database. Write `~/lab/release/gate.sh`, executable, which takes one image reference and:

  - refuses a reference that is **not pinned by digest**
  - refuses an image with **no signature from `~/lab/release/cosign.pub`**
  - refuses an image with **no SBOM**
  - refuses an image with a **fixable HIGH or CRITICAL** vulnerability on **any** of its platforms, scanning the registry with the database already downloaded
  - exits `0` for anything else, and non-zero when it refuses
hints:
  - "`case $ref in *@sha256:*) ;; *) exit 1 ;; esac` matches a pinned reference."
  - "`docker buildx imagetools inspect REF --format '{{json .SBOM}}' | jq length` is 0 for an image with no SBOM."
  - "`trivy image --image-src remote --platform linux/arm64 --exit-code 1 …` scans one platform from the registry."
setup: |
  @include shared/swarm.sh
  @include shared/app.sh
  @include shared/registry.sh
  @include shared/build.sh
  @include shared/release.sh
  @include shared/suspects.sh
  rm -f /home/learner/lab/release/gate.sh
  trivy image -q --download-db-only
checks:
  - name: gate.sh is executable
    run: '[ -x /home/learner/lab/release/gate.sh ] && echo executable'
    expect: executable
  - name: It refuses status:1, a tag
    run: cd /home/learner/lab/release && out=$(./gate.sh 127.0.0.1:5000/status:1 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c 'not pinned by digest')"
    expect: "1 1"
  - name: It refuses unsigned:1, which has no signature
    run: cd /home/learner/lab/release && out=$(./gate.sh 127.0.0.1:5000/unsigned@$(crane digest 127.0.0.1:5000/unsigned:1) 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c 'has no signature from')"
    expect: "1 1"
  - name: It refuses forged:1, signed with a key that is not the team's
    run: cd /home/learner/lab/release && out=$(./gate.sh 127.0.0.1:5000/forged@$(crane digest 127.0.0.1:5000/forged:1) 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c 'has no signature from')"
    expect: "1 1"
  - name: It refuses nosbom:1, which has no SBOM
    run: cd /home/learner/lab/release && out=$(./gate.sh 127.0.0.1:5000/nosbom@$(crane digest 127.0.0.1:5000/nosbom:1) 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c 'has no SBOM')"
    expect: "1 1"
  - name: It refuses old:1, which has fixable HIGH vulnerabilities
    run: cd /home/learner/lab/release && out=$(./gate.sh 127.0.0.1:5000/old@$(crane digest 127.0.0.1:5000/old:1) 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c 'fixable HIGH or CRITICAL vulnerabilities on')"
    expect: "1 1"
  - name: It passes release 1 by digest, from any directory
    run: cd / && out=$(/home/learner/lab/release/gate.sh 127.0.0.1:5000/status@$(crane digest 127.0.0.1:5000/status:1) 2>&1); rc=$?; echo "$rc $(printf '%s' "$out" | grep -c '^passed')"
    expect: "0 1"
solution: |
  cd /home/learner/lab/release
  cat > gate.sh <<'EOF'
  #!/bin/sh
  # gate.sh IMAGE@DIGEST: exits 0 only for a release that may be deployed
  ref=$1
  key=/home/learner/lab/release/cosign.pub
  case $ref in
    *@sha256:*) ;;
    *) echo "refused: $ref is not pinned by digest"; exit 1 ;;
  esac
  cosign verify --key "$key" --insecure-ignore-tlog=true "$ref" >/dev/null 2>&1 ||
    { echo "refused: $ref has no signature from $key"; exit 1; }
  [ "$(docker buildx imagetools inspect "$ref" --format '{{json .SBOM}}' | jq 'length')" -gt 0 ] 2>/dev/null ||
    { echo "refused: $ref has no SBOM"; exit 1; }
  for platform in $(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}' |
      jq -r '.manifests[] | select(.platform.os != "unknown") | .platform.os + "/" + .platform.architecture'); do
    trivy image -q --skip-db-update --image-src remote --platform "$platform" --scanners vuln \
        --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$ref" >/dev/null 2>&1 ||
      { echo "refused: $ref has fixable HIGH or CRITICAL vulnerabilities on $platform"; exit 1; }
  done
  echo "passed: $ref"
  EOF
  chmod +x gate.sh
  cd /home/learner
```
