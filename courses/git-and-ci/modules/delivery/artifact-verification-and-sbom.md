---
id: artifact-verification-and-sbom
title: "Artifact verification and provenance"
summary: "A release that cannot be checked is a rumour. This lesson gives one version a tag, a tarball, an image, an SBOM and a signed manifest that names all four by hash or digest, then walks the gate that checks every one of those claims before anything is allowed to run — and watches a changed byte, an edited manifest and a denied package each stop a deployment that would otherwise have gone out."
minutes: 120
objectives:
  - "Read a release as evidence rather than as an announcement: tag, tarball, image, SBOM, manifest"
  - "Follow a chain of custody from one signature to the artifacts it ultimately covers"
  - "Verify artifacts against recorded checksums with `sha256sum -c`, and read what it says when one fails"
  - "Verify a detached signature over a text file with the same mechanism a signed Git tag uses"
  - "Generate a CycloneDX SBOM from an image by digest, offline, and read what it does and does not tell you"
  - "Enforce a policy over that SBOM — a component floor, denied packages, denied licenses — and read its refusal"
  - "Watch a tampered artifact, an edited manifest and a denied component each refuse a deployment"
  - "Run the whole gate from a workflow with `act --job verify`, where nothing deploys that has not verified"
sources:
  - title: "Trivy: SBOM generation"
    url: https://trivy.dev/latest/docs/supply-chain/sbom/
  - title: "CycloneDX: specification overview"
    url: https://cyclonedx.org/specification/overview/
  - title: "ssh-keygen(1): signing and allowed signers"
    url: https://man.openbsd.org/ssh-keygen
  - title: "git verify-tag"
    url: https://git-scm.com/docs/git-verify-tag
resources:
  - title: "GNU coreutils: the sha2 utilities"
    url: https://www.gnu.org/software/coreutils/manual/html_node/sha2-utilities.html
    kind: reference
    note: "`sha256sum` and `sha256sum -c`, including what the warning lines mean."
  - title: "SLSA: security levels"
    url: https://slsa.dev/spec/v1.0/levels
    kind: docs
    note: "A ladder for exactly this subject: what a build has to prove about itself, and in what order."
  - title: "NTIA: the minimum elements for an SBOM"
    url: https://www.ntia.gov/report/2021/minimum-elements-software-bill-materials-sbom
    kind: docs
    note: "What an SBOM is expected to contain, which is a short and surprisingly readable list."
---

Every lesson in this module so far has moved artifacts around on trust. The build said it published a digest and the ledger wrote it down; the promotion read the ledger and started a container. At no point did anything check that the tarball on disk was the tarball that was built, that the image in the registry was still the image that was tested, or that the person who approved it was the person named in the approval.

This lesson is the gate. One version gets five things: a signed tag on its source, a tarball of that source, an image in the registry, an SBOM describing what is inside the image, and a manifest that names all four by hash or digest and is signed. Then a verifier checks every single claim, in an order that matters, and refuses to deploy if any of them is wrong.

The interesting part is not that the checks pass. It is what each check is for, and what it is like to watch one fail.

## What a release left behind

The lab starts with 1.0.0 released and running.

```console runnable
$ curl -s http://127.0.0.1:8085/
app 1.0.0 6fe6e6ff8a0d

$ sh tools/verify.sh 1.0.0
ok  the manifest is signed by day@yard.example
ok  the checksum file is the one the manifest names
dist/app-1.0.0.tar.gz: OK
sbom/app-1.0.0.cdx.json: OK
ok  the source tag v1.0.0 is signed and points at 6fe6e6ff8a0d
ok  the registry serves 1.0.0 at the digest the manifest names
ok  the policy allows it: 73 components, nothing denied
verify: 1.0.0 is fit to deploy
```

Eight lines of output: six checks — one of which speaks for itself, in two lines — and then a verdict. Read them in order, because the order is the design:

1. **The manifest is signed.** Nothing further would mean anything if this failed, because every other check reads its answer out of the manifest.
2. **The checksum file is the one the manifest names.** The signature covers the manifest; the manifest covers the checksum file by hash. Without this link, anybody could rewrite the checksum file and the signature would still verify perfectly — it was never a signature over the artifacts.
3. **The artifacts match the checksum file.** This is `sha256sum -c`, printing one line per file, and these two lines are the only place in the whole chain where the actual bytes on disk are read.
4. **The source tag is signed, and points at the commit the manifest names.** Two different claims in one line: the tag has a valid signature, and it is the commit the release says it is.
5. **The registry still serves that version at the digest the manifest names.** The previous lesson moved a tag on purpose and showed how little a tag promises. This is the check that notices.
6. **What is inside the image is allowed.** The policy, which is the only check here that is about the content of the software rather than its identity.

Then a last line that is not a check but a verdict: `verify: 1.0.0 is fit to deploy`.

## The manifest

```console runnable
$ cat release/app-1.0.0.manifest
version 1.0.0
tag v1.0.0
commit 6fe6e6ff8a0d19b6fd7755a5e2e92eeb6a010700
image sha256:984237e7ab7ba5de0f4d1fee473d28dabb15449965923ef88534e68ebad64979
sums 17cdbc65448799b53eb74990f0b7c5c8145c3a53ca62a39bdb8042cc5ba2b18d
signer day@yard.example

$ cat release/app-1.0.0.sums
f352dbb0c44e9c9ec250362ef4818274d6056d24f0d175156e0531f502eee5e3  dist/app-1.0.0.tar.gz
55fbb69afdfc6dc4132ea4653e139ace2ee4dc0f4adc37c370a739087e45a879  sbom/app-1.0.0.cdx.json

$ /bin/ls release dist sbom
dist:
app-1.0.0.tar.gz

release:
app-1.0.0.manifest
app-1.0.0.manifest.sig
app-1.0.0.sums

sbom:
app-1.0.0.cdx.json
```

Six lines of plain text. The version and the tag name are labels; `commit` is a full object name, `image` is a digest, and `sums` is the SHA-256 of the checksum file. Beside it on disk is `app-1.0.0.manifest.sig`, which is a detached signature over exactly these bytes.

The checksum file is in the format `sha256sum` reads and writes: a hash, two spaces, a path. Two entries, because this release has two files — the source tarball and the SBOM. The SBOM is in there deliberately: a bill of materials that is not covered by the release's own integrity checks is a document anybody can swap.

So the chain of custody is four links long, and each link is a hash or a signature:

```
signature → manifest → checksum file → the tarball and the SBOM
                    ↳ commit (an object name is a hash)
                    ↳ image (a digest is a hash)
```

Follow it in the other direction and you get the sentence that matters: if the signature verifies and every hash matches, then these bytes are the bytes that whoever holds that key released.

## The verifier

It is seventy-one lines of shell and worth reading in full, because a gate you cannot read is a gate you are trusting rather than using.

```console runnable
$ cat tools/verify.sh
#!/bin/sh
# verify.sh — every claim the manifest makes, checked before anything is allowed to run
set -e
v=${1:?verify.sh needs a version}
: "${REGISTRY:=127.0.0.1:5000}"
: "${KEYS:=../keys}"
m="release/app-$v.manifest"
[ -f "$m" ] || {
	echo "verify: there is no manifest for $v" >&2
	exit 1
}
[ -f "$m.sig" ] || {
	echo "verify: the manifest for $v carries no signature" >&2
	exit 1
}

# 1 — the manifest is signed by somebody this project trusts
who=$(sed -n 's/^signer //p' "$m")
ssh-keygen -Y verify -f "$KEYS/allowed_signers" -I "$who" -n file -s "$m.sig" < "$m" > /dev/null 2>&1 || {
	echo "verify: the manifest for $v is not signed by anyone this project trusts" >&2
	exit 1
}
printf 'ok  the manifest is signed by %s\n' "$who"

# 2 — the checksum file is the one the manifest named
s="release/app-$v.sums"
[ -f "$s" ] || {
	echo "verify: the manifest names a checksum file that is not here" >&2
	exit 1
}
[ "$(sed -n 's/^sums //p' "$m")" = "$(sha256sum "$s" | cut -d' ' -f1)" ] || {
	echo "verify: $s is not the checksum file the manifest signed for" >&2
	exit 1
}
printf 'ok  the checksum file is the one the manifest names\n'

# 3 — and the artifacts match it
sha256sum -c "$s" || {
	echo "verify: an artifact does not match the checksum the release recorded" >&2
	exit 1
}

# 4 — the source the artifacts came from is tagged and signed
t=$(sed -n 's/^tag //p' "$m")
c=$(sed -n 's/^commit //p' "$m")
git verify-tag "$t" > /dev/null 2>&1 || {
	echo "verify: the source tag $t is missing or not signed" >&2
	exit 1
}
[ "$(git rev-parse --verify --quiet "$t^{commit}")" = "$c" ] || {
	echo "verify: $t does not point at the commit the manifest names" >&2
	exit 1
}
printf 'ok  the source tag %s is signed and points at %s\n' "$t" "$(git rev-parse --short=12 "$c")"

# 5 — the registry still serves the bytes the manifest names
d=$(sed -n 's/^image //p' "$m")
now=$(crane digest --insecure "$REGISTRY/app:$v" 2> /dev/null) || {
	echo "verify: the registry has nothing tagged $v" >&2
	exit 1
}
[ "$now" = "$d" ] || {
	echo "verify: the registry serves $now for $v and the manifest names $d" >&2
	exit 1
}
printf 'ok  the registry serves %s at the digest the manifest names\n' "$v"

# 6 — and what is inside it is allowed
sh tools/policy.sh "sbom/app-$v.cdx.json"

printf 'verify: %s is fit to deploy\n' "$v"
```

Four things in it are worth saying out loud.

The signer identity comes out of the manifest and is then handed to `ssh-keygen -Y verify` as the identity to check — which sounds circular and is not. The trust root is `keys/allowed_signers`, a file this repository did not write, mapping identities to public keys. If the manifest claims to be signed by somebody with no entry in that file, verification fails for lack of a key; if it claims an identity that is in the file, the signature must have been made by that identity's key. Changing the claimed signer does not help a forger, because they still cannot produce a signature for it.

The `-n file` argument is the signature's namespace. The same key signs Git tags under the namespace `git`, and a signature made in one namespace does not verify in the other, which stops a signed commit from being replayed as a signed release manifest.

`sha256sum -c` is given the whole checksum file, not one file at a time, so one invocation covers the release. Its output goes straight through to the caller — this is the one place in this lesson where a tool's own report is better than anything the script could say about it.

And the policy is a separate program. `verify.sh` runs `tools/policy.sh` and inherits its exit status, which keeps the question "is this artifact what it says it is?" apart from the question "do we want it?". They fail for different reasons and the second one changes far more often.

## The policy

```console runnable
$ cat policy/policy.txt
# the rules every release has to satisfy, one per line
# an SBOM with almost nothing in it is a broken SBOM, not a small image
min-components 20
# a runtime image has no business carrying these
denied-package bash
denied-package git
denied-package openssl
# licenses this project will not ship
denied-license AGPL-1.0-only
denied-license AGPL-3.0-only

$ cat tools/policy.sh
#!/bin/sh
# policy.sh — the rules in policy/policy.txt, applied to one SBOM
set -e
s=${1:?policy.sh needs an sbom}
p=${2:-policy/policy.txt}
[ -f "$s" ] || {
	echo "policy: there is no sbom at $s" >&2
	exit 1
}
n=$(jq -r '(.components // []) | length' "$s")
min=$(sed -n 's/^min-components //p' "$p" | tail -n 1)
: "${min:=1}"
[ "$n" -ge "$min" ] || {
	echo "policy: the sbom lists $n components and the policy asks for at least $min" >&2
	exit 1
}
bad=""
for pkg in $(sed -n 's/^denied-package //p' "$p"); do
	hit=$(jq -r --arg p "$pkg" '[.components[] | select(.name == $p) | "\(.name)/\(.version)"] | join(" ")' "$s")
	if [ -n "$hit" ]; then bad="$bad $hit"; fi
done
for lic in $(sed -n 's/^denied-license //p' "$p"); do
	hit=$(jq -r --arg l "$lic" '[.components[] | select(((.licenses // []) | map(.license.id // .license.name)) | index($l)) | .name] | join(",")' "$s")
	if [ -n "$hit" ]; then bad="$bad $lic($hit)"; fi
done
[ -z "$bad" ] || {
	echo "policy: the release is refused for:$bad" >&2
	exit 1
}
printf 'ok  the policy allows it: %s components, nothing denied\n' "$n"
```

The policy is a text file with one rule per line, and the tool that reads it is thirty lines long. Three kinds of rule:

- `min-components 20` is a floor. An SBOM listing four components for an image like this one is not a lean image, it is a broken scan — a tool that could not read the package database and produced a document anyway. The floor catches a class of failure that is otherwise invisible, because an empty report looks exactly like a clean report.
- `denied-package` names software that has no business being in a runtime image. The matching is exact and against the component name from the SBOM.
- `denied-license` names licenses this project will not ship, matched against the license identifiers in the SBOM.

What is deliberately *not* here is a vulnerability threshold, and the reason is honest rather than pedagogical: a vulnerability database is a network resource, this machine has none, and a scanner with no database reports zero findings on everything. That is the most dangerous output in this lesson — a gate that passes because it is broken. An air-gapped pipeline mirrors the advisory feed and then applies thresholds against it in exactly the place `policy.sh` sits; what you cannot do is pretend the check happened.

## A version to release

```console runnable
$ printf "%s\n" "" "The image is described before it is released." >> README.md; git commit -q -am "docs: say that the image is described first"; sh tools/build.sh 1.1.0 HEAD
built 1.1.0 sha256:c1359fd565833b7ddfb84722e41462189a636efcde87ad8b7b3417a015f8abfc
packaged dist/app-1.1.0.tar.gz

$ sh tools/sbom.sh 1.1.0
described 1.1.0: 73 components in sbom/app-1.1.0.cdx.json
```

One commit, then a build that does two things: it writes `dist/app-1.1.0.tar.gz` from `git archive`, and it builds and pushes an image whose digest it records. The tarball and the image come from the same commit, which is the only reason the release can later claim they go together.

Then the SBOM, read from the registry by digest rather than from the local tag — the point being to describe the artifact that was published, not whatever happens to be in the local image store under that name.

## What the SBOM says

```console runnable
$ jq -r ".bomFormat, .specVersion, (.components | length)" sbom/app-1.1.0.cdx.json
CycloneDX
1.7
73

$ jq -r ".metadata.component | .type, .name" sbom/app-1.1.0.cdx.json
container
127.0.0.1:5000/app@sha256:c1359fd565833b7ddfb84722e41462189a636efcde87ad8b7b3417a015f8abfc

$ jq -r ".components[] | \"\(.name) \(.version) \(if ((.licenses // []) | length) > 0 then (.licenses | map(.license.id // .license.name) | join(\",\")) else \"-\" end)\"" sbom/app-1.1.0.cdx.json | head -6
alpine 3.24.2 -
alpine-baselayout-data 3.7.2-r1 GPL-2.0-only
alpine-baselayout 3.7.2-r1 GPL-2.0-only
alpine-keys 2.6-r0 MIT
alpine-release 3.24.2-r0 MIT
aom-libs 3.14.1-r0 BSD-2-Clause,custom

$ jq -r "[.components[] | (.licenses // []) | map(.license.id // .license.name)[]] | unique | join(\" \")" sbom/app-1.1.0.cdx.json | fold -s -w 96
0BSD 2-clause Apache-2.0 BSD-2-Clause BSD-3-Clause Beerware Domain FTL GD GPL-2.0-only 
GPL-2.0-or-later GPL-3.0-or-later IJG ISC LGPL-2.1-or-later LGPL-3.0-or-later Libpng MIT 
MPL-2.0 Public Public-Domain X-11 Zlib bzip-2-1.0.6 curl custom libtiff license

$ jq -r "[.components[] | select(((.licenses // []) | map(.license.id // .license.name)) | index(\"GPL-3.0-or-later\")) | \"\(.name) \(.version)\"] | .[]" sbom/app-1.1.0.cdx.json
gettext-envsubst 1.0-r0

$ trivy image --quiet --format cyclonedx --scanners license --output ../second.cdx.json "127.0.0.1:5000/app@$(cat state/digest-1.1.0.txt)"; jq -r "[.components[].name] | sort | join(\" \")" sbom/app-1.1.0.cdx.json > ../names-1.txt; jq -r "[.components[].name] | sort | join(\" \")" ../second.cdx.json > ../names-2.txt; cmp ../names-1.txt ../names-2.txt; echo "same components exit status $?"
same components exit status 0

$ jq -r ".serialNumber, .metadata.timestamp" sbom/app-1.1.0.cdx.json ../second.cdx.json
urn:uuid:23cf8e18-ac82-428c-8974-b12637110695
2026-10-21T15:42:22+00:00
urn:uuid:ee172600-3004-449e-b8ef-6291fb1e0b24
2026-10-21T15:42:22+00:00
```

It is CycloneDX 1.7 with seventy-three components, and the document's subject — `metadata.component` — is the image by digest, not by tag. An SBOM that described `app:1.1.0` would be a document about a name.

The component list is what you would expect of an Alpine-based image: the base layout, the package manager, the shell, the C library, and then nginx and its modules. The license column is more interesting than it looks. Most entries are SPDX identifiers (`MIT`, `GPL-2.0-only`, `BSD-2-Clause`), `alpine` itself has none at all, and `aom-libs` has two — one identifier and one free-text fragment. Look at the full list of distinct licenses in the image and the free text becomes obvious: alongside real identifiers there are fragments like `Public`, `Domain`, `2-clause`, `custom` and `license`, which are what happens when a scanner splits a free-text license field into words. That is not a bug you can fix from here, and it is the practical reason a license rule should name SPDX identifiers: those are the entries a tool produced from a controlled vocabulary, and the rest are prose.

The scanner found exactly one component under `GPL-3.0-or-later` — `gettext-envsubst`. Keep that in mind for two sections' time.

The last pair of commands is the detail that governs how an SBOM must be stored. Generating the document twice from the same digest produces the same components — the comparison of sorted component lists is byte-identical — and two different documents, because each carries a fresh `serialNumber`. The bill of materials is reproducible; the file is not. So a release records the checksum of the SBOM *it published*, and keeps that file. Regenerating it later to check a hash would fail for a reason that has nothing to do with the software.

## Releasing it

```console runnable
$ sh tools/release.sh 1.1.0
released 1.1.0: tag v1.1.0, release/app-1.1.0.manifest signed by day@yard.example

$ cat release/app-1.1.0.manifest
version 1.1.0
tag v1.1.0
commit fabb0d1dbc48abe1916dd71bd807c62091978862
image sha256:c1359fd565833b7ddfb84722e41462189a636efcde87ad8b7b3417a015f8abfc
sums ecde92e5b2fbbf751c7efc138170a3de13ca35bc02530ab82888cabd70106482
signer day@yard.example

$ git verify-tag v1.1.0
Good "git" signature for day@yard.example with ED25519 key SHA256:nbZV/u5nJ0MXTLlbr4Z80y40W2F+YaGWZEEBAqdeK/w
```

`release.sh` tags, hashes, describes and signs in one go. The tag is signed with the same key as the manifest, and `git verify-tag` reports it in Git's own words — `Good "git" signature for day@yard.example`, with the fingerprint of the key that made it. The lab's key is generated when the lab is created, so that fingerprint is this run's and yours will differ; what must not differ is the identity, because that is what `allowed_signers` binds.

The manifest now names commit `fabb0d1dbc48…`, image `sha256:c1359fd56583…` and a checksum file hashing to `ecde92e5b2fb…`. Three hashes and a signature over all of them.

```console runnable
$ sh tools/verify.sh 1.1.0
ok  the manifest is signed by day@yard.example
ok  the checksum file is the one the manifest names
dist/app-1.1.0.tar.gz: OK
sbom/app-1.1.0.cdx.json: OK
ok  the source tag v1.1.0 is signed and points at fabb0d1dbc48
ok  the registry serves 1.1.0 at the digest the manifest names
ok  the policy allows it: 73 components, nothing denied
verify: 1.1.0 is fit to deploy
```

Six checks, one verdict, and nothing deployed yet — verification is a separate act from deployment, which is what makes the next three sections possible.

## One byte

```console runnable
$ cp dist/app-1.1.0.tar.gz ../keep.tar.gz; printf "x" >> dist/app-1.1.0.tar.gz; /bin/ls -l dist/app-1.1.0.tar.gz ../keep.tar.gz | sed "s/.*learner //"
3721 Oct 21 15:42 ../keep.tar.gz
3722 Oct 21 15:42 dist/app-1.1.0.tar.gz

$ sh tools/verify.sh 1.1.0; echo "tampered exit status $?"
ok  the manifest is signed by day@yard.example
ok  the checksum file is the one the manifest names
dist/app-1.1.0.tar.gz: FAILED
sbom/app-1.1.0.cdx.json: OK
sha256sum: WARNING: 1 computed checksum did NOT match
verify: an artifact does not match the checksum the release recorded
tampered exit status 1

$ sh tools/deploy.sh 1.1.0; echo "deploy exit status $?"
deploy: 1.1.0 did not verify; nothing was deployed
deploy exit status 1

$ curl -s http://127.0.0.1:8085/
app 1.0.0 6fe6e6ff8a0d

$ cp ../keep.tar.gz dist/app-1.1.0.tar.gz; sha256sum -c release/app-1.1.0.sums
dist/app-1.1.0.tar.gz: OK
sbom/app-1.1.0.cdx.json: OK
```

A copy is kept, a single `x` is appended to the tarball, and the file grows from 3721 bytes to 3722. Then the verifier runs, and this is the output to read closely:

The first two checks pass, because they are about the manifest and the checksum file, neither of which was touched. Then `sha256sum -c` prints `dist/app-1.1.0.tar.gz: FAILED` and, on the next line, its own summary: `sha256sum: WARNING: 1 computed checksum did NOT match`. The SBOM is reported `OK` in between, which is worth noticing — the check tells you *which* artifact is wrong, and that is most of a diagnosis.

Then `deploy.sh` is asked to deploy it and refuses with one line: `deploy: 1.1.0 did not verify; nothing was deployed`. It runs the same verifier, discards its output, and reports only its own refusal — because a deploy tool's job is to be unambiguous about whether it deployed, not to explain. The front door still answers `app 1.0.0`, from the version that was already there.

Restoring the file from the copy makes `sha256sum -c` say `OK` twice again. One byte, caught, with no judgement required from anybody.

## A manifest that was edited

Now attack the other end of the chain: leave the artifacts alone and change what the manifest says about them.

```console runnable
$ cp release/app-1.1.0.manifest ../keep.manifest; sed -i "s/^image sha256:../image sha256:00/" release/app-1.1.0.manifest; head -4 release/app-1.1.0.manifest
version 1.1.0
tag v1.1.0
commit fabb0d1dbc48abe1916dd71bd807c62091978862
image sha256:00359fd565833b7ddfb84722e41462189a636efcde87ad8b7b3417a015f8abfc

$ sh tools/verify.sh 1.1.0; echo "forged exit status $?"
verify: the manifest for 1.1.0 is not signed by anyone this project trusts
forged exit status 1

$ cp ../keep.manifest release/app-1.1.0.manifest; sh tools/verify.sh 1.1.0 | head -1
ok  the manifest is signed by day@yard.example
```

The first two characters of the image digest become zeroes, so the manifest now names an image that almost certainly does not exist. The verifier's answer is not the one a careless reader would predict:

```
verify: the manifest for 1.1.0 is not signed by anyone this project trusts
```

It never reached the digest check. The signature is over the manifest's bytes, so editing any character of it — the digest, the version, the signer's own name — invalidates the signature, and the first gate refuses. That is the whole reason the gates are in that order. Putting `sha256sum -c` first would have the verifier reading hashes out of a document it has not yet established anything about.

Which raises the fair question of why the digest check exists at all, if the manifest cannot be edited without detection. Because the registry is not covered by the signature. A genuine, correctly signed manifest can name a digest that the registry no longer serves under that tag — which is exactly what the previous lesson produced by rebuilding a version — and in that situation nothing is forged and everything is wrong. The signature protects the claims; the digest check protects against the world moving underneath them.

Restoring the manifest from the copy brings the first check back.

## A component the policy will not have

The last gate is the only one that can refuse an artifact that is exactly what it claims to be.

```console runnable
$ printf "%s\n" "denied-package curl" "denied-license GPL-3.0-or-later" >> policy/policy.txt; tail -4 policy/policy.txt
denied-license AGPL-1.0-only
denied-license AGPL-3.0-only
denied-package curl
denied-license GPL-3.0-or-later

$ sh tools/policy.sh sbom/app-1.1.0.cdx.json; echo "policy exit status $?"
policy: the release is refused for: curl/8.22.0-r0 GPL-3.0-or-later(gettext-envsubst)
policy exit status 1

$ sh tools/verify.sh 1.1.0; echo "verify exit status $?"
ok  the manifest is signed by day@yard.example
ok  the checksum file is the one the manifest names
dist/app-1.1.0.tar.gz: OK
sbom/app-1.1.0.cdx.json: OK
ok  the source tag v1.1.0 is signed and points at fabb0d1dbc48
ok  the registry serves 1.1.0 at the digest the manifest names
policy: the release is refused for: curl/8.22.0-r0 GPL-3.0-or-later(gettext-envsubst)
verify exit status 1

$ git checkout -- policy/policy.txt; sh tools/policy.sh sbom/app-1.1.0.cdx.json
ok  the policy allows it: 73 components, nothing denied
```

Two rules are added: `curl` as a denied package and `GPL-3.0-or-later` as a denied license. Both are present in this image, and the refusal names both with evidence attached — `curl/8.22.0-r0` with its version, and the license with the component that carries it, `gettext-envsubst`. A policy failure that does not say what failed is a policy failure you will disable within a week.

Running the full verifier shows where in the sequence this lands: four `ok` lines, the two that the checksum check prints for itself, and then the refusal — the fifth `ok` would have been the policy's own, and it never comes. Every claim about identity held — the artifact is genuine, signed, checksummed and correctly published — and it is refused anyway. That distinction is the point of keeping the policy last and separate: identity failures mean somebody made a mistake or is lying to you, and content failures mean the software is not acceptable. Two problems, two owners, two fixes.

Restoring the policy file makes it pass again. Note which of the two was easier to change.

## And then it deploys

```console runnable
$ sh tools/release.sh 1.1.0; echo "again exit status $?"
release: v1.1.0 is already released
again exit status 1

$ sh tools/deploy.sh 1.1.0
deployed 1.1.0: app 1.1.0 fabb0d1dbc48

$ curl -s http://127.0.0.1:8085/
app 1.1.0 fabb0d1dbc48
```

Releasing 1.1.0 a second time is refused — `release: v1.1.0 is already released` — because the tag exists, and a release that can be issued twice is a release nobody can cite. Then the deploy, which runs the whole gate again before doing anything, and the front door moves to 1.1.0.

## The pipeline

```console runnable
$ cat .github/workflows/verify.yml
name: verify
on: push
env:
  # the version this run builds, describes, releases and then has to justify
  VERSION: "1.2.0"
jobs:
  build:
    runs-on: self-hosted
    steps:
      - name: build, describe and release the version
        run: |
          cd "$REPO"
          sh tools/build.sh "$VERSION" HEAD
          sh tools/sbom.sh "$VERSION"
          sh tools/release.sh "$VERSION"
  verify:
    runs-on: self-hosted
    needs: build
    steps:
      - name: nothing deploys that does not verify
        run: |
          cd "$REPO"
          sh tools/verify.sh "$VERSION"
      - name: and then it deploys
        run: |
          cd "$REPO"
          sh tools/deploy.sh "$VERSION"

$ act push -l
time="2026-10-21T15:42:23Z" level=info msg="Using docker host 'unix:///var/run/docker.sock', and daemon socket 'unix:///var/run/docker.sock'"
Stage  Job ID  Job name  Workflow name  Workflow file  Events
0      build   build     verify         verify.yml     push  
1      verify  verify    verify         verify.yml     push  
```

Two jobs: `build` produces everything, and `verify` checks it and then deploys. The checking step and the deploying step are separate steps in the same job for a plain reason — a step that fails stops the ones after it, so `deploy.sh` cannot run unless `verify.sh` has already exited zero. The gate is in the shell script, where you can run it by hand, and the workflow merely refuses to skip it.

```console runnable
$ act push --job verify -P self-hosted=-self-hosted --env REPO="$PWD" > ../pipeline.log 2>&1; echo "act exit status $?"
act exit status 0

$ grep -E "Run Set up job|  \| |Job succeeded|Job failed" ../pipeline.log
[verify/build] ⭐ Run Set up job
[verify/build]   | built 1.2.0 sha256:d1c554ef26e9e1c8236daf3711a21534ca1aa3250670729f5611429a8566e271
[verify/build]   | packaged dist/app-1.2.0.tar.gz
[verify/build]   | described 1.2.0: 73 components in sbom/app-1.2.0.cdx.json
[verify/build]   | released 1.2.0: tag v1.2.0, release/app-1.2.0.manifest signed by day@yard.example
[verify/build] 🏁  Job succeeded
[verify/verify] ⭐ Run Set up job
[verify/verify]   | ok  the manifest is signed by day@yard.example
[verify/verify]   | ok  the checksum file is the one the manifest names
[verify/verify]   | dist/app-1.2.0.tar.gz: OK
[verify/verify]   | sbom/app-1.2.0.cdx.json: OK
[verify/verify]   | ok  the source tag v1.2.0 is signed and points at fabb0d1dbc48
[verify/verify]   | ok  the registry serves 1.2.0 at the digest the manifest names
[verify/verify]   | ok  the policy allows it: 73 components, nothing denied
[verify/verify]   | verify: 1.2.0 is fit to deploy
[verify/verify]   | deployed 1.2.0: app 1.2.0 fabb0d1dbc48
[verify/verify] 🏁  Job succeeded
```

`act --job verify` runs the build it needs first, so one command carries a version from a commit to a running container through every check in this lesson: built, packaged, described, released, then eight lines of verification, then deployed. The `ok` lines in the job log are the same lines the shell printed, which is the most useful property a pipeline can have — it runs what you can run.

```console runnable
$ curl -s http://127.0.0.1:8085/
app 1.2.0 fabb0d1dbc48

$ git tag -l
v1.0.0
v1.1.0
v1.2.0

$ cat state/releases.txt
1.0.0 sha256:984237e7ab7ba5de0f4d1fee473d28dabb15449965923ef88534e68ebad64979 6fe6e6ff8a0d19b6fd7755a5e2e92eeb6a010700
1.1.0 sha256:c1359fd565833b7ddfb84722e41462189a636efcde87ad8b7b3417a015f8abfc fabb0d1dbc48abe1916dd71bd807c62091978862
1.2.0 sha256:d1c554ef26e9e1c8236daf3711a21534ca1aa3250670729f5611429a8566e271 fabb0d1dbc48abe1916dd71bd807c62091978862

$ /bin/ls release
app-1.0.0.manifest
app-1.0.0.manifest.sig
app-1.0.0.sums
app-1.1.0.manifest
app-1.1.0.manifest.sig
app-1.1.0.sums
app-1.2.0.manifest
app-1.2.0.manifest.sig
app-1.2.0.sums
```

Three versions released, three signed tags, three manifests, and the registry holding three digests. Look at the last two lines of the release ledger: 1.1.0 and 1.2.0 were built from the same commit, `fabb0d1dbc48…`, and have different digests, because the version is a build argument that ends up inside the image. Same source, two artifacts, each one released on its own evidence — which is a perfectly ordinary thing to do and completely untraceable without the records this lesson built.

For the tag signing this leans on, see [[signing-and-releases]]; for the object names and integrity checks underneath all of it, [[maintenance-and-integrity]]; and for `needs`, job logs and what a hosted runner adds, [[github-actions]].
```task
id: ver-the-release-that-can-prove-itself
title: The release that can prove what it is
goal: |
  `~/lab/delivery/attesting` holds the lab: a project in `work` whose tools build and package a version, describe it with an SBOM, release it behind a signed manifest, check every claim that manifest makes and refuse to deploy anything that fails; a registry on `127.0.0.1:5000`; and `1.0.0` released, verified and serving on `127.0.0.1:8085`.

  Take a new version through the whole flow. Commit something, then build, describe, release, verify and deploy `1.1.0`. Write four files in the lab directory:

  - `manifest.txt`: the manifest the release wrote;
  - `sums.txt`: the checksum file that manifest names;
  - `verify.txt`: everything the verifier printed about `1.1.0`;
  - `front.txt`: what the front door answered once it was deployed.

  The version must end up serving the image its own manifest names, and the release must still verify when you are done.
hints:
  - 'The tools run in this order and each one complains if the previous has not been run: `build.sh`, `sbom.sh`, `release.sh`, `verify.sh`, `deploy.sh`.'
  - 'Every tool takes the version as its first argument — `sh tools/build.sh 1.1.0 HEAD`.'
  - '`release.sh` refuses a version with nothing committed to release: make a commit first.'
  - 'The manifest and the checksum file are written into `release/`.'
  - 'The front door is `curl -s http://127.0.0.1:8085/`.'
checks:
  - name: The manifest names a version, a tag, a commit, an image, a checksum file and a signer
    run: 'cd /home/learner/lab/delivery/attesting && grep -c -e "^version 1.1.0$" -e "^tag v1.1.0$" -e "^commit [0-9a-f]\{40\}$" -e "^image sha256:[0-9a-f]\{64\}$" -e "^sums [0-9a-f]\{64\}$" -e "^signer .\+@.\+$" manifest.txt'
    expect: "6"
  - name: And it is the manifest the release signed
    run: 'cd /home/learner/lab/delivery/attesting && cmp -s manifest.txt work/release/app-1.1.0.manifest && cmp -s sums.txt work/release/app-1.1.0.sums && echo the-same'
    expect: "the-same"
  - name: The whole release verifies
    run: 'cd /home/learner/lab/delivery/attesting/work && sh tools/verify.sh 1.1.0 > /dev/null && echo verified'
    expect: "verified"
  - name: Both artifacts match the checksums it recorded
    run: 'cd /home/learner/lab/delivery/attesting/work && sha256sum -c release/app-1.1.0.sums | grep -c ": OK$"'
    expect: "2"
  - name: And the SBOM is one of them
    run: 'cd /home/learner/lab/delivery/attesting/work && grep -c " sbom/app-1.1.0.cdx.json$" release/app-1.1.0.sums'
    expect: "1"
  - name: The source tag is signed by the project's key
    run: 'cd /home/learner/lab/delivery/attesting/work && git verify-tag v1.1.0 2>&1 | grep -c "^Good \"git\" signature for day@yard.example"'
    expect: "1"
  - name: The saved verifier output is a pass, every check
    run: 'cd /home/learner/lab/delivery/attesting && grep -c "^ok  " verify.txt'
    expect: "5"
  - name: Ending in a verdict
    run: 'cd /home/learner/lab/delivery/attesting && grep -c "^verify: 1.1.0 is fit to deploy$" verify.txt'
    expect: "1"
  - name: And what is running is the image the manifest names
    run: 'cd /home/learner/lab/delivery/attesting/work && d=$(sed -n "s/^image //p" release/app-1.1.0.manifest) && grep -q "^app 1.1.0 " ../front.txt && docker inspect --format "{{.Config.Image}}" app-live | grep -c "@$d$"'
    expect: "1"
setup: |
  VERIFY_DIR=/home/learner/lab/delivery/attesting
  @include shared/verify-start.sh
solution: |
  D=/home/learner/lab/delivery/attesting
  cd $D/work
  printf "%s\n" "" "Every release carries its own evidence." >> README.md
  git commit -q -am "docs: say that a release carries its evidence"
  sh tools/build.sh 1.1.0 HEAD
  sh tools/sbom.sh 1.1.0
  sh tools/release.sh 1.1.0
  cp release/app-1.1.0.manifest $D/manifest.txt
  cp release/app-1.1.0.sums $D/sums.txt
  sh tools/verify.sh 1.1.0 > $D/verify.txt
  sh tools/deploy.sh 1.1.0
  curl -s http://127.0.0.1:8085/ > $D/front.txt
```
```task
id: ver-the-byte-that-stopped-a-deployment
title: The byte that stopped a deployment
goal: |
  `~/lab/delivery/tampering` holds the same lab, with `1.0.0` released, verified and serving on `127.0.0.1:8085`.

  Prove the gate is load-bearing. Commit something and release `1.1.0` the usual way — build, describe, release — and then, before deploying it, change one byte of its source tarball and try to deploy it anyway. Keep what happened, repair the artifact, and only then deploy. Write five files in the lab directory:

  - `refusal.txt`: everything the verifier printed about the damaged release;
  - `deploy-refusal.txt`: what the deploy tool said when asked to deploy it;
  - `during.txt`: what the front door was answering while the deploy was being refused;
  - `repaired.txt`: the checksum check passing again after you put the artifact back;
  - `after.txt`: what the front door answered once `1.1.0` really was deployed.

  Do not re-release the version and do not edit any checksum: the release that deploys at the end must be the one that was signed at the start.
hints:
  - 'A copy costs nothing: `cp dist/app-1.1.0.tar.gz ../keep.tar.gz` before you damage it.'
  - '`printf "x" >> dist/app-1.1.0.tar.gz` is enough to change it.'
  - 'Both tools write their refusals to the standard error stream, so capture with `> file 2>&1`.'
  - '`sha256sum -c release/app-1.1.0.sums` is the check the verifier runs over the artifacts.'
  - 'The front door is `curl -s http://127.0.0.1:8085/`.'
checks:
  - name: The verifier named the artifact that was wrong
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^dist/app-1.1.0.tar.gz: FAILED$" refusal.txt'
    expect: "1"
  - name: And said the other one was fine
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^sbom/app-1.1.0.cdx.json: OK$" refusal.txt'
    expect: "1"
  - name: And refused the release for it
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^verify: an artifact does not match the checksum the release recorded$" refusal.txt'
    expect: "1"
  - name: But the checks before it still passed, so the manifest itself was not the problem
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^ok  " refusal.txt'
    expect: "2"
  - name: The deploy tool refused and said nothing was deployed
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^deploy: 1.1.0 did not verify; nothing was deployed$" deploy-refusal.txt'
    expect: "1"
  - name: And while it was refusing, the old version was still serving
    run: 'cd /home/learner/lab/delivery/tampering && grep -c "^app 1.0.0 " during.txt'
    expect: "1"
  - name: The repair brought both checksums back
    run: 'cd /home/learner/lab/delivery/tampering && grep -c ": OK$" repaired.txt'
    expect: "2"
  - name: The release that verifies now is the one that was signed then
    run: 'cd /home/learner/lab/delivery/tampering/work && [ "$(git rev-list -n 1 v1.1.0)" = "$(sed -n "s/^commit //p" release/app-1.1.0.manifest)" ] && sh tools/verify.sh 1.1.0 > /dev/null && echo verified'
    expect: "verified"
  - name: And the new version is serving the image its manifest names
    run: 'cd /home/learner/lab/delivery/tampering/work && d=$(sed -n "s/^image //p" release/app-1.1.0.manifest) && grep -q "^app 1.1.0 " ../after.txt && docker inspect --format "{{.Config.Image}}" app-live | grep -c "@$d$"'
    expect: "1"
setup: |
  VERIFY_DIR=/home/learner/lab/delivery/tampering
  @include shared/verify-start.sh
solution: |
  D=/home/learner/lab/delivery/tampering
  cd $D/work
  printf "%s\n" "" "One byte is enough to stop a deployment." >> README.md
  git commit -q -am "docs: say what one byte is enough for"
  sh tools/build.sh 1.1.0 HEAD
  sh tools/sbom.sh 1.1.0
  sh tools/release.sh 1.1.0
  cp dist/app-1.1.0.tar.gz $D/keep.tar.gz
  printf "x" >> dist/app-1.1.0.tar.gz
  sh tools/verify.sh 1.1.0 > $D/refusal.txt 2>&1
  sh tools/deploy.sh 1.1.0 > $D/deploy-refusal.txt 2>&1
  curl -s http://127.0.0.1:8085/ > $D/during.txt
  cp $D/keep.tar.gz dist/app-1.1.0.tar.gz
  sha256sum -c release/app-1.1.0.sums > $D/repaired.txt
  sh tools/deploy.sh 1.1.0
  curl -s http://127.0.0.1:8085/ > $D/after.txt
```
```task
id: ver-the-policy-that-refuses-a-genuine-artifact
title: The policy that refuses a genuine artifact
goal: |
  `~/lab/delivery/policing` holds the same lab, with `1.0.0` released, verified and serving on `127.0.0.1:8085`.

  Refuse a release that is exactly what it says it is. Commit something and release `1.1.0`, then read its SBOM and find two things the image really contains: a package, and a license identifier. Neither may be one the lesson already used — not the package `curl`, and not the license `GPL-3.0-or-later`. Add both to the policy, collect the refusals, then put the policy back and deploy. Write six files in the lab directory:

  - `package.txt`: the package you chose, as `name/version`, exactly as the policy reports it;
  - `license.txt`: the license identifier you chose, on a line by itself;
  - `refusal.txt`: what the policy tool said when run against the SBOM on its own;
  - `verify-refusal.txt`: everything the verifier printed, with the policy refusal as its last line;
  - `restored.txt`: what the policy tool said once the policy was back as it was;
  - `front.txt`: what the front door answered once `1.1.0` was deployed.

  The policy file must end up exactly as it started.
hints:
  - 'The SBOM lists every component with its version and licenses: `jq -r ".components[] | \"\(.name) \(.version)\"" sbom/app-1.1.0.cdx.json`.'
  - 'For the licenses an image carries: `jq -r "[.components[] | (.licenses // []) | map(.license.id // .license.name)[]] | unique | .[]" sbom/app-1.1.0.cdx.json`.'
  - 'The rules are lines in `policy/policy.txt`: `denied-package <name>` and `denied-license <identifier>`.'
  - '`sh tools/policy.sh sbom/app-1.1.0.cdx.json` runs the policy by itself, and the refusal goes to the standard error stream.'
  - '`git checkout -- policy/policy.txt` puts the policy back the way it was.'
checks:
  - name: A package was chosen, with its version
    run: 'cd /home/learner/lab/delivery/policing && grep -cE "^[a-z0-9._+-]+/[0-9][^ ]*$" package.txt'
    expect: "1"
  - name: And a license identifier
    run: 'cd /home/learner/lab/delivery/policing && grep -cE "^[A-Za-z0-9.+-]+$" license.txt'
    expect: "1"
  - name: Neither of them the ones the lesson used
    run: 'cd /home/learner/lab/delivery/policing && [ -s package.txt ] && [ -s license.txt ] && cat package.txt license.txt | grep -c -e "^curl/" -e "^GPL-3.0-or-later$"; true'
    expect: "0"
  - name: The policy refused the release and named the package it found
    run: 'cd /home/learner/lab/delivery/policing && grep -q "^policy: the release is refused for:" refusal.txt && grep -cF "$(cat package.txt)" refusal.txt'
    expect: "1"
  - name: And named the license with the component that carries it
    run: 'cd /home/learner/lab/delivery/policing && grep -cF "$(cat license.txt)(" refusal.txt'
    expect: "1"
  - name: The verifier got all the way to the policy before refusing
    run: 'cd /home/learner/lab/delivery/policing && grep -c "^ok  " verify-refusal.txt'
    expect: "4"
  - name: And the policy was the last word
    run: 'cd /home/learner/lab/delivery/policing && tail -n 1 verify-refusal.txt | grep -c "^policy: the release is refused for:"'
    expect: "1"
  - name: With the policy back as it was, the same release is allowed
    run: 'cd /home/learner/lab/delivery/policing && grep -c "^ok  the policy allows it: " restored.txt'
    expect: "1"
  - name: And the policy file really is back as it was
    run: 'cd /home/learner/lab/delivery/policing/work && [ -f release/app-1.1.0.manifest.sig ] && git status --short policy/policy.txt | grep -c .; true'
    expect: "0"
  - name: The release that was refused on policy alone verifies and is serving
    run: 'cd /home/learner/lab/delivery/policing/work && sh tools/verify.sh 1.1.0 > /dev/null && grep -c "^app 1.1.0 " ../front.txt'
    expect: "1"
setup: |
  VERIFY_DIR=/home/learner/lab/delivery/policing
  @include shared/verify-start.sh
solution: |
  D=/home/learner/lab/delivery/policing
  cd $D/work
  printf "%s\n" "" "A genuine artifact can still be refused." >> README.md
  git commit -q -am "docs: say that genuine is not the same as acceptable"
  sh tools/build.sh 1.1.0 HEAD
  sh tools/sbom.sh 1.1.0
  sh tools/release.sh 1.1.0
  jq -r '.components[] | select(.name == "busybox") | "\(.name)/\(.version)"' sbom/app-1.1.0.cdx.json > $D/package.txt
  printf "MPL-2.0\n" > $D/license.txt
  printf "denied-package busybox\n" >> policy/policy.txt
  printf "denied-license MPL-2.0\n" >> policy/policy.txt
  sh tools/policy.sh sbom/app-1.1.0.cdx.json > $D/refusal.txt 2>&1
  sh tools/verify.sh 1.1.0 > $D/verify-refusal.txt 2>&1
  git checkout -- policy/policy.txt
  sh tools/policy.sh sbom/app-1.1.0.cdx.json > $D/restored.txt
  sh tools/deploy.sh 1.1.0
  curl -s http://127.0.0.1:8085/ > $D/front.txt
```
```task
id: ver-the-pipeline-that-will-not-skip-the-gate
title: The pipeline that will not skip the gate
goal: |
  `~/lab/delivery/justifying` holds the same lab, with `1.0.0` released, verified and serving on `127.0.0.1:8085`, and a workflow in `.github/workflows/verify.yml` whose `build` job builds, describes and releases the version in its `env:` block while its `verify` job checks the release and then deploys it.

  Run that pipeline twice and let the gate decide both times. First run it as it stands, so `1.2.0` goes out. Then make the policy refuse something the image contains, point the workflow at `1.3.0`, and run it again — the release must be built and signed, and must not be deployed. Write six files in the lab directory:

  - `first.log`: everything the first run printed;
  - `first-status.txt`: the exit status of that first `act`, on a line by itself;
  - `mid.txt`: what the front door answered between the two runs;
  - `second.log`: everything the second run printed;
  - `second-status.txt`: the exit status of the second `act`;
  - `after.txt`: what the front door answered once the second run had failed.

  Ask for the `verify` job both times, and do not deploy anything by hand.
hints:
  - '`act push --job verify -P self-hosted=-self-hosted --env REPO="$PWD"` runs the chain; selecting a job also runs what that job needs.'
  - 'Redirect a run with `> log 2>&1` to keep everything it printed, and `echo "$?"` immediately afterwards for its status.'
  - 'The version is the `VERSION:` line in the workflow''s `env:` block.'
  - '`denied-package curl` in `policy/policy.txt` denies something this image really contains.'
  - 'The front door is `curl -s http://127.0.0.1:8085/`.'
checks:
  - name: The first run passed, both jobs
    run: 'cd /home/learner/lab/delivery/justifying && [ "$(cat first-status.txt)" = "0" ] && grep -c "Job succeeded" first.log'
    expect: "2"
  - name: And it was the gate that let it deploy
    run: 'cd /home/learner/lab/delivery/justifying && grep -c -e "verify: 1.2.0 is fit to deploy" -e "deployed 1.2.0" first.log'
    expect: "2"
  - name: Which the front door then showed
    run: 'cd /home/learner/lab/delivery/justifying && grep -c "^app 1.2.0 " mid.txt'
    expect: "1"
  - name: The second run failed
    run: 'cd /home/learner/lab/delivery/justifying && [ "$(cat second-status.txt)" = "1" ] && echo failed'
    expect: "failed"
  - name: Although it built and signed the release
    run: 'cd /home/learner/lab/delivery/justifying && grep -c "released 1.3.0" second.log'
    expect: "1"
  - name: It was refused on policy
    run: 'cd /home/learner/lab/delivery/justifying && grep -c "policy: the release is refused for:" second.log'
    expect: "1"
  - name: And deployed nothing
    run: 'cd /home/learner/lab/delivery/justifying && grep -q "released 1.3.0" second.log && grep -c "deployed 1.3.0" second.log; true'
    expect: "0"
  - name: The release it would not deploy is on disk, signed
    run: 'cd /home/learner/lab/delivery/justifying/work && [ -f release/app-1.3.0.manifest.sig ] && git verify-tag v1.3.0 2>&1 | grep -c "^Good \"git\" signature"'
    expect: "1"
  - name: And the front door is still on the version that did verify
    run: 'cd /home/learner/lab/delivery/justifying/work && d=$(sed -n "s/^image //p" release/app-1.2.0.manifest) && grep -q "^app 1.2.0 " ../after.txt && docker inspect --format "{{.Config.Image}}" app-live | grep -c "@$d$"'
    expect: "1"
setup: |
  VERIFY_DIR=/home/learner/lab/delivery/justifying
  @include shared/verify-start.sh
solution: |
  D=/home/learner/lab/delivery/justifying
  cd $D/work
  act push --job verify -P self-hosted=-self-hosted --env REPO="$PWD" > $D/first.log 2>&1
  echo "$?" > $D/first-status.txt
  curl -s http://127.0.0.1:8085/ > $D/mid.txt
  printf "denied-package curl\n" >> policy/policy.txt
  sed -i 's/^  VERSION: "1.2.0"$/  VERSION: "1.3.0"/' .github/workflows/verify.yml
  act push --job verify -P self-hosted=-self-hosted --env REPO="$PWD" > $D/second.log 2>&1
  echo "$?" > $D/second-status.txt
  curl -s http://127.0.0.1:8085/ > $D/after.txt
```
```quiz
id: ver-why-the-signature-gate-is-first
question: "Two characters of the manifest's `image` digest were changed and the verifier answered `verify: the manifest for 1.1.0 is not signed by anyone this project trusts` — it never reached the digest check. Why are the gates in that order, and why is there a digest check at all?"
options:
  - id: a
    text: "Because every later check reads its expected value out of the manifest, so the manifest's authenticity has to be settled before any of those values mean anything; the digest check survives because the registry is outside the signature — a genuine manifest can name a digest the registry no longer serves under that tag"
    correct: true
  - id: b
    text: "Because signature verification is the cheapest of the checks, and a gate should run its cheapest test first; the digest check is a redundant second opinion kept for diagnostics"
  - id: c
    text: "Because the signature covers the digest, which makes the digest check redundant for signed releases — it exists only for releases published before the project started signing manifests"
  - id: d
    text: "Because `ssh-keygen` locks the file while verifying, so running it later would race with the other checks reading the manifest"
explanation: |
  The order is not an optimisation, it is the structure of the argument. Gates two to six all ask "does the world match what the manifest says?", and that question is worth asking only once you know the manifest is the one the release signed. Put `sha256sum -c` first and you have a verifier reading hashes out of a document of unknown provenance — it would faithfully confirm that the artifacts match whatever an attacker wrote. The digest check then covers the one claim the signature cannot: the signature fixes the *text*, including the digest, but it says nothing about what the registry is serving under the tag `1.1.0` today. The previous lesson produced exactly that situation by rebuilding a version, where nothing is forged and everything is wrong. Answer **b** gets the reason backwards — the policy check is far cheaper than a signature verification, and it is last — and demotes a real check to a nicety. Answer **c** is the mistake the lesson is built to prevent: the signature binds the manifest's claim about the digest, not the registry's behaviour. Answer **d** invents a locking problem; nothing here writes to the manifest while it is being read.
```
```quiz
id: ver-what-the-sums-line-is-for
question: "The manifest contains `sums 17cdbc654487...`, the SHA-256 of `release/app-1.0.0.sums`, which is itself a list of hashes of the tarball and the SBOM. Why not sign the checksum file directly and drop a link from the chain?"
options:
  - id: a
    text: "Either arrangement can work, but something has to bind the checksum file to the release: with the `sums` line, one signature covers the manifest, the manifest covers the checksum file by hash, and the checksum file covers the artifacts — remove the binding and anyone can substitute a checksum file that matches artifacts of their choosing"
    correct: true
  - id: b
    text: "Because `sha256sum` cannot read a file that has a detached signature beside it, so the checksum file has to be left unsigned"
  - id: c
    text: "Because a signature over the checksum file would only cover the hashes and not the file names, which is the part an attacker would change"
  - id: d
    text: "Because the manifest has to be signed anyway for the tag check, and signing two files with one key would make both signatures invalid"
explanation: |
  The lesson's arrangement is one of several that work; what matters is that no link is missing. Here the chain is signature → manifest → checksum file → artifacts, and every step is a hash or a signature. Imagine dropping the `sums` line: the manifest is still signed, the artifacts are still checksummed, and the file holding those checksums is now covered by nothing — so an attacker replaces both the artifacts and the checksum file, `sha256sum -c` reports two cheerful `OK` lines, and the signature over the manifest still verifies, because the manifest never mentioned the file that was swapped. The verifier would pass. That is why `verify.sh` spends a whole gate on a hash comparison that looks like bookkeeping. Answer **b** is simply false — a detached signature is a separate file and changes nothing about reading the original. Answer **c** misstates what a signature covers: it covers the file's bytes, names included. Answer **d** invents a rule about key reuse; the same key signs the tag and the manifest in this very lesson, in different namespaces, and both verify.
```
```quiz
id: ver-why-keep-the-sbom-you-published
question: "The SBOM was generated twice from the same image digest. The sorted component lists were byte-identical and the two documents were not: each carried a different `serialNumber`. What does that mean for how a release stores its SBOM?"
options:
  - id: a
    text: "The release must keep the exact file it published and record that file's checksum, because the bill of materials is reproducible while the document is not — regenerating it later would produce a correct SBOM that fails the release's own integrity check"
    correct: true
  - id: b
    text: "The SBOM should be left out of the checksum file, since a document that cannot be reproduced cannot meaningfully be checksummed"
  - id: c
    text: "The serial number should be stripped before hashing, which is what makes SBOM checksums portable between tools"
  - id: d
    text: "Nothing in particular: the difference is a bug in the scanner, and a correct tool would produce identical bytes for identical input"
explanation: |
  A CycloneDX document identifies itself with a serial number, and a fresh one is generated per run; a timestamp usually varies too. So "the SBOM of this digest" is a stable fact and "the SBOM file" is not, which means the only file whose checksum belongs in the release is the one that actually went out. Lose it and you cannot restore it from the same inputs — you can produce an equally true document that hashes differently, and your own verifier will refuse it. That is an argument for keeping published artifacts, not for trusting regeneration. Answer **b** gives up the thing worth having: an SBOM outside the integrity chain is a document anybody can swap, which the lesson's chain of custody exists to prevent. Answer **c** describes a normalisation step that no tool in this pipeline performs, and inventing one locally would mean your hashes agree with nobody else's. Answer **d** calls a deliberate feature a bug: the serial number is there to identify this document among several, and the specification asks for it.
```
```quiz
id: ver-why-a-component-floor
question: "The policy's first rule is `min-components 20`, a floor on how many components the SBOM must list. There is no vulnerability threshold anywhere in it. What is the floor for?"
options:
  - id: a
    text: "To catch a scan that silently failed: a tool that could not read the package database still writes a valid document, and an almost empty report is indistinguishable from a clean one unless something asserts that the report has content"
    correct: true
  - id: b
    text: "To stop releases of images too small to be worth deploying, which is a proxy for someone having built from a scratch base by mistake"
  - id: c
    text: "To bound the cost of the policy checks, since every rule is evaluated against every component and an enormous SBOM would make the gate slow"
  - id: d
    text: "To satisfy the SBOM specification, which requires at least twenty components for a document to be considered complete"
explanation: |
  The dangerous output of any scanner is not a finding, it is silence. A tool that cannot read the package database, or that was pointed at the wrong layer, or that ran before the image was pulled, emits a well-formed document listing almost nothing — and every rule applied to that document passes, because the rules look for things and there is nothing there. A floor is the cheapest possible assertion that the scan happened: this image has seventy-three components, and a report claiming four is not a lean image, it is a broken scan. The missing vulnerability threshold is the same honesty applied to this machine: a vulnerability database is a network resource there is none of here, and a scanner with no database finds nothing in everything — so the lesson refuses to perform the check rather than perform it emptily. An air-gapped pipeline mirrors the advisory feed and then applies thresholds exactly where `policy.sh` sits. Answer **b** turns a self-check into a size preference. Answer **c** has the economics inverted: the floor is a lower bound, so it never limits anything's cost. Answer **d** invents a requirement; neither CycloneDX nor the SBOM minimum-elements guidance says anything of the kind.
```
