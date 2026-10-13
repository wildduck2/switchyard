---
id: scout-and-triage
title: Scanning and triage
summary: "A scanner matches the packages in an image against advisories and reports the ones known to be vulnerable. Scan with Trivy, read a report for what matters, whether a fix exists and whether the code can be reached, and fail a pipeline on what you can fix. Then record your decisions: in an ignore file with an expiry date, or as a VEX statement that other people's scanners read too. Learn when a clean report means that nothing was scanned. Then take the measure of `docker scout`, whose other half is not a scanner at all."
minutes: 25
objectives:
  - Scan an image with Trivy and read a finding's package, severity, status and fixed version
  - Fail a pipeline on HIGH and CRITICAL findings that have a fix
  - Record a triage decision in an ignore file with an expiry date, or as an OpenVEX statement
  - Tell a clean report from a scan that saw nothing
  - Find your way around `docker scout` beyond scanning, from what runs with no account to local Rego policies and the `enroll`, `repo`, `push`, `watch` and `environment` loop
sources:
  - title: "Trivy: vulnerability scanning"
    url: https://trivy.dev/docs/v0.74/guide/scanner/vulnerability/
  - title: OpenVEX specification
    url: https://github.com/openvex/spec/blob/main/OPENVEX-SPEC.md
  - title: Docker Scout
    url: https://docs.docker.com/scout/
resources:
  - title: Trivy
    url: https://github.com/aquasecurity/trivy
    kind: tool
    note: "The scanner the sandbox has, for images, SBOMs, file systems and Dockerfiles."
  - title: "docker scout cves"
    url: https://docs.docker.com/reference/cli/docker/scout/cves/
    kind: docs
    note: "Docker's scanner, with filters, VEX and output formats; most commands need a Docker account."
---

## How a scanner works

A scanner lists the packages in an image, the way the SBOM in the first lesson did, and looks each one up in a database of advisories: the distributions' own security trackers, such as Alpine's and Debian's, GitHub's advisory database for language packages, and the NVD. Trivy downloads its database on the first scan, 118 MiB from `mirror.gcr.io`, which takes about a minute, and again once it is a day old. After that a scan takes a second or two.

```console runnable
$ trivy image -q --scanners vuln alpine:3.19.0
...
alpine:3.19.0 (alpine 3.19.0)
=============================
Total: 48 (UNKNOWN: 0, LOW: 19, MEDIUM: 23, HIGH: 6, CRITICAL: 0)

┌──────────┬────────────────┬──────────┬────────┬───────────────────┬───────────────┬────────────────────────────────┐
│ Library  │ Vulnerability  │ Severity │ Status │ Installed Version │ Fixed Version │             Title              │
├──────────┼────────────────┼──────────┼────────┼───────────────────┼───────────────┼────────────────────────────────┤
│ busybox  │ CVE-2023-42363 │ MEDIUM   │ fixed  │ 1.36.1-r15        │ 1.36.1-r17    │ busybox: use-after-free in awk │
...
```

`-q` hides the log, and `--scanners vuln` leaves out the secret scanner that `trivy image` also runs. The table is wide; `-f json` and jq give one line per finding:

```console runnable
$ trivy image -q --scanners vuln -f json alpine:3.19.0 > report.json
$ jq -r '.Results[].Vulnerabilities[] | select(.Severity == "HIGH") | "\(.VulnerabilityID) \(.PkgName) \(.InstalledVersion) -> \(.FixedVersion)"' report.json
CVE-2024-6119 libcrypto3 3.1.4-r2 -> 3.1.7-r0
CVE-2024-6119 libssl3 3.1.4-r2 -> 3.1.7-r0
CVE-2025-26519 musl 1.2.4_git20230717-r4 -> 1.2.4_git20230717-r5
CVE-2026-40200 musl 1.2.4_git20230717-r4 -> 1.2.4_git20230717-r6
CVE-2025-26519 musl-utils 1.2.4_git20230717-r4 -> 1.2.4_git20230717-r5
CVE-2026-40200 musl-utils 1.2.4_git20230717-r4 -> 1.2.4_git20230717-r6
```

Three things to read into those lines:

- **A finding is a CVE in a package.** One OpenSSL advisory shows up twice, for `libcrypto3` and `libssl3`, two packages built from the same source. The 48 findings are 21 CVEs: `jq '[.Results[].Vulnerabilities[].VulnerabilityID] | unique | length'`.
- **Severity has a source.** Alpine rates no vulnerabilities, so Trivy borrows another vendor's rating and warns `Using severities from other vendors`. `SeveritySource` says whose: the NVD's for CVE-2024-6119, and none for CVE-2026-40200, which only Red Hat has rated so far. `VendorSeverity` and `CVSS` hold every rating: CVE-2024-6119 scores 7.5 at the NVD and 5.9 at Red Hat. A severity is a starting point, not the risk in your image.
- **An unsupported release is a finding in itself.** Trivy warns `This OS version is no longer supported by the distribution` for Alpine 3.19, and `The vulnerability detection may be insufficient`: its repositories get no more fixes, and nobody promises to keep recording advisories for it.

## What matters

The first question for every finding is its `Status`:

| Status | Means | Do |
| --- | --- | --- |
| `fixed` | a newer package version fixes it | rebuild on a newer base, or upgrade the package |
| `affected` | no fix exists yet | decide whether it reaches you; mitigate or accept it for now |
| `fix_deferred`, `will_not_fix` | the distribution has put the fix off, or decided against it | the same |

The two images below are opposites:

- **`alpine:3.19.0`**: all 48 findings are `fixed`. `RUN apk upgrade --no-cache` on top of it leaves none, and so does `alpine:3.22`, the supported release.
- **`debian:trixie-slim`**: 154 findings, 43 of them HIGH, and not one with a fix: 152 `affected` and 2 `fix_deferred`. `--ignore-unfixed` shows none of them.

Fixed findings are work you can do today, which makes them what a pipeline should fail on. Unfixed ones need a decision each, and their number is a reason to choose a smaller base: the slim Debian image carries 78 packages, among them `apt`, `bash` and `util-linux`, that a finished application rarely runs.

The second question is whether the vulnerable code can be reached. CVE-2011-3374 is in `apt-key`, which does not check whether a key has been revoked; it has been in every Debian image since 2011. A container that never runs `apt` after it is built is not affected, and saying so, with a reason, is triage.

```quiz
id: unfixed-debian
question: "`trivy image debian:trixie-slim` reports 154 findings, 43 of them HIGH. With `--ignore-unfixed` it reports none. What does that mean?"
options:
  - "The HIGH findings are false positives"
  - text: "None of them has a fixed package yet, so there is nothing to upgrade to; each needs a decision, or a smaller base image"
    correct: true
  - "`--ignore-unfixed` hides findings older than a year"
  - "Debian fixes vulnerabilities without changing package versions"
explain: "`affected`, `fix_deferred` and `will_not_fix` all mean no newer package fixes it. A gate on fixable findings passes; the risk is still there until someone decides about it."
```

## A gate in a pipeline

```sh
trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 IMAGE
```

`--exit-code 1` makes any finding left after the filters fail the command. Against the three images: `alpine:3.19.0` fails, and `alpine:3.22` and `debian:trixie-slim` pass. Other flags a pipeline uses:

| Flag | Does |
| --- | --- |
| `--pkg-types os` or `library` | only distribution packages, or only language packages |
| `-f sarif -o trivy.sarif` | a report GitHub code scanning can show on a pull request |
| `--skip-db-update` | uses the database already downloaded, as a cached CI step does |

The scanner is software you download and run with your pipeline's secrets, so pin its version and check its checksum, as the sandbox's image does. In March 2026 an attacker published a malicious Trivy release and moved most tags of its GitHub Action; Keeping base images current, the last lesson in this module, looks at what that means for tags.

## Recording decisions

A decision that lives only in someone's head is made again on every scan. Trivy reads three kinds of record.

**`.trivyignore`**, in the folder you run Trivy from, lists IDs, each with an expiry date:

```text
# only apk links OpenSSL in this image; look again before the date
CVE-2024-6119 exp:2026-12-31
```

Until the date the finding is gone from the report; after it, the finding is back and fails the gate again. An entry whose date has passed is ignored. An entry without a date hides the finding for good, long after the reason for it is forgotten.

**`.trivyignore.yaml`**, passed with `--ignorefile`, names packages and records why:

```yaml
vulnerabilities:
  - id: CVE-2024-6119
    purls:
      - pkg:apk/alpine/libssl3
    statement: TLS is terminated by the proxy; this image makes no outgoing TLS connections
    expired_at: 2026-12-31
```

This one removes `libssl3`'s finding and keeps `libcrypto3`'s. `--show-suppressed` lists what the records removed, with their source.

**VEX**, Vulnerability Exploitability eXchange, is a standard statement about one vulnerability in one product: `not_affected`, `affected`, `fixed` or `under_investigation`. Unlike an ignore file it is written for others: published with the image, it lets their scanners reach the same conclusion. This one is in OpenVEX:

```json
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
```

- A `not_affected` statement needs a **justification**: `component_not_present`, `vulnerable_code_not_present`, `vulnerable_code_not_in_execute_path`, `vulnerable_code_cannot_be_controlled_by_adversary` or `inline_mitigations_already_exist`.
- A **product** is a package URL. Trivy matches it with or without the version and qualifiers, so `pkg:apk/alpine/libssl3` covers `pkg:apk/alpine/libssl3@3.1.4-r2?arch=aarch64&distro=3.19.0`. An image's URL, `pkg:oci/NAME`, with packages as `subcomponents`, limits the statement to that image; the image's URL alone covers every package in it.
- `trivy image --vex vex.json` applies it, and `--show-suppressed` lists the finding with status `not_affected` and the justification.

```quiz
id: ignore-expiry
question: "`.trivyignore` has the line `CVE-2024-6119 exp:2026-12-31`. What happens in the pipeline on January 1, 2027?"
options:
  - "Nothing: the entry keeps ignoring the CVE until someone removes it"
  - "Trivy fails with an error about an expired entry"
  - text: "The finding is reported again, and a gate on it fails until someone fixes it or renews the decision"
    correct: true
  - "Trivy deletes the line from the file"
explain: "An expired entry is skipped. That is the point of the date: a decision gets looked at again instead of being forgotten."
```

## When a clean report means nothing

A scan can pass because it found nothing to scan:

- **BuildKit's SBOM.** The first lesson's `sbom.spdx.json` is an in-toto statement, which `trivy sbom` refuses as an unknown format. Its `predicate`, the SPDX document itself, is worse: Trivy logs `Unsupported os family="none"` and `Supported files for scanner(s) not found`, prints a summary whose only row is dashes, and exits 0, `--exit-code 1` or not. The SPDX that BuildKit's scanner writes names no operating system, and Trivy looks up distribution packages through it. Scan the image, or an SBOM that Trivy wrote: `trivy image --format cyclonedx -o sbom.cdx.json IMAGE`, then `trivy sbom sbom.cdx.json` reports the same 48 findings.
- **A deleted package database**, as the first lesson showed: the packages are there, and the scanner cannot see them.
- **An unsupported release**, whose advisories nobody has to keep up to date.

Read a pipeline's scan log, not only its exit code, and fail it when the log says nothing was scanned.

```quiz
id: empty-scan
question: "A CI job runs `trivy sbom --exit-code 1 sbom.spdx.json` on the SPDX document BuildKit attached, and it passes. The log shows `Unsupported os family=\"none\"`. What was checked?"
options:
  - "Every package in the SBOM, and none was vulnerable"
  - "Only the language packages"
  - text: "Nothing: Trivy found no operating system to match the packages against"
    correct: true
  - "Only the packages that have a fixed version"
explain: "Scan the image, or an SBOM Trivy wrote itself, which names the OS. An empty report is only good news when the log says what was scanned."
```

## Secrets and Dockerfiles

The same tool looks for more than vulnerabilities:

- **`--scanners secret`**, on by default in `trivy image`, finds keys and tokens in the image's files. An `.env` file copied into an image, with an AWS access key and secret in it, comes back as two CRITICAL findings, `aws-access-key-id` and `aws-secret-access-key`, with their line numbers.
- **`trivy config .`** checks a Dockerfile against rules like the CIS benchmark's. `FROM alpine:latest` and `RUN apk add curl` without a `USER` or `HEALTHCHECK` get `DS-0001` for the `latest` tag, `DS-0002` for running as root, `DS-0025` for `apk add` without `--no-cache`, and `DS-0026` for the missing health check.

## Docker Scout

Docker's own scanner is a CLI plugin, `docker scout`, which analyzes the image locally and asks Docker's service about the packages it finds; most commands need a Docker account. `quickview` summarizes, `cves` lists, `compare` diffs two images, and `recommendations` suggests base images with fewer vulnerabilities. Its filters match Trivy's: `--only-severity critical,high`, `--only-fixed`, and `--exit-code`, which exits with 2 when anything is left. `--ignore-base` hides what came from the base image, to show what your own layers added.

Scout reads VEX too, with a catch: `--vex-location DIR` loads statements, and `--vex-author` decides whose count. By default only authors matching `<.*@docker.com>` do, so your own statements need `--vex-author '<.*@example.com>'`.

### The two halves of the CLI

`quickview` and `cves` are the ones you reach for, and they make Scout look like Trivy with an
account attached. The plugin is bigger than that, and splits in two:

- **Analysis**, run against an artifact you have: `quickview`, `cves`, `sbom`, `compare`,
  `recommendations`, `policy`.
- **A fleet**, run against an organization: `enroll`, `repo`, `watch`, `push`, `environment`,
  `integration`, `config`, `attestation`, `cache`.

The second half is the part worth knowing exists, because it is the difference between scanning an
image and having a continuous picture of what is deployed. Those commands need a Docker
organization, so what follows is read from the plugin's help except where output is shown.

### What runs with no account at all

Three commands touch nothing but your own machine. The version, which also prints a large ASCII
logo above the line that matters:

```console runnable
$ docker scout version | grep version:
version: v1.23.1 (go1.26.3 - darwin/arm64)
```

`cache df` names two separate stores and the variable that moves one of them:

```console runnable
$ docker scout cache df
Docker Scout temporary directory to generate SBOMs is located at:
   <tmp>/docker-scout
  this path can be configured using the  DOCKER_SCOUT_CACHE_DIR  environment variable

You currently don't have any temporary data.

Docker Scout cached SBOMs are located at:
   ~/.docker/scout/sbom

You currently don't have any cached SBOMs.
```

A scratch directory for generating SBOMs, and a cache of finished ones under `~/.docker`.
`docker scout cache prune` empties them, and `cache df` is how you find out whether that is worth
doing. `DOCKER_SCOUT_CACHE_DIR` is named by the output rather than by any `--help`, which is the
only place it turns up.

`config` keeps two keys, and says so when it holds neither:

```console runnable
$ docker scout config
Configuration empty. See docker scout config --help for details.
```

From its help, the keys are **`organization`** - "Namespace of the Docker organization to be used
by default if it cannot be inferred from the image reference" - and **`epss`**, which adds EPSS
scores to the CVE list. `docker scout config organization my-org-namespace` sets one and
`docker scout config organization` prints it, so it is the usual three-shape get/set/list.

One thing every invocation above printed first:

```console
    i New version 1.26.0 available (installed version is 1.23.1) at https://github.com/docker/scout-cli
```

A version check on each run, in the output rather than beside it. Anything parsing Scout's output
has to tolerate that line.

### `policy`: the analysis command that needs no service

`docker scout policy` is the exception in the analysis half - "evaluates Rego policies against an
image **entirely locally** and displays the policy evaluation results". Policies come from a
built-in default set, from OCI bundles, or from your own files:

```text
  -e, --exit-code                   Return exit code '2' if policies are not met, '0' otherwise
      --only-policy strings         Comma separated list of policies to evaluate
      --policy-bundle stringArray   OCI reference of a policy bundle to evaluate (repeatable)
      --policy-config string        Path or http(s) URL to a JSON file configuring policy enablement and inputs
      --policy-dir stringArray      Path to a directory of local .rego policy files (repeatable)
      --policy-file stringArray     Path or http(s) URL to a .rego policy file (repeatable)
      --result-file string          Write the full Rego evaluation result (pass, violations, query bindings and OPA metrics) of each evaluated policy to a JSON file (useful when iterating on local --policy-file policies)
```

Note `--exit-code` returns **2**, the same value `cves --exit-code` uses, so one gate can treat
"findings left" and "policy not met" alike. `--result-file` is for writing policies rather than
running them: it dumps every violation and OPA metric, which is how you debug a `.rego` that is
quietly passing. And `policy publish` packages local `.rego` files into an OCI bundle and pushes it
to a registry - a policy set distributed exactly like an image, which is what `--policy-bundle`
then consumes.

### The fleet half

- **`sbom`** generates or displays an SBOM, and takes more than an image: "Images, OCI layout
  directories, Tarball archives, as created by `docker save`, Local directory or file". It also has
  a convenience the others share - "If no image is specified, the most recently built image is
  used."
- **`push IMAGE`** uploads an image's analysis: `--sbom` to create and upload SBOMs, `--secrets` to
  scan for secrets, `--author` and `--timestamp` to record provenance, `--dry-run` to do everything
  except send it.
- **`watch`** is `push` on a loop over a registry: `--registry` and `--repository` to choose what,
  `--tag` taking a *regular expression*, `--interval` seconds between checks (default 60),
  `--workers` concurrent uploads (default 3), `--sbom` on by default, `--all-images` to take
  everything rather than only what appeared while it ran, and `--refresh-registry` to re-list
  repositories each pass. Its own example watches two registries at once:

  ```console runnable
  $ docker scout watch --org my-org --repository registry-1.example.com/repo-1 --repository registry-2.example.com/repo-2
  ```

- **`environment`** (alias `env`) records which image is in which named environment, and then
  `compare --to-env prod` diffs against whatever is there. `compare`'s targets are worth seeing
  together: `--to` an image, directory or archive, `--to-env` an environment, `--to-latest` the
  most recently processed image, `--to-ref` to pick one reference out of a multi-reference tarball.
- **`repo`** has `enable`, `disable` and `list` - Scout is turned on per repository, not per
  account.
- **`enroll ORG`** is the one-time step that makes an organization a Scout organization at all.
- **`integration`** has `list`, `configure` and `delete`, for the outside systems Scout reports
  into.
- **`attestation`** has `get` and `list`, for reading the attestations Scout attaches to an image.

The shape to take away: `enroll` once, `repo enable` per repository, then `push` or `watch` keeps
the data current, `environment` records what is where, and `compare --to-env` answers the question
a one-off scan cannot - what changed between what is deployed and what is about to be.


```command
id: fixable-gate
question: "Scan `localhost:5000/app:1` so that the command fails only when a HIGH or CRITICAL vulnerability has a fix."
accept:
  - trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 localhost:5000/app:1
  - trivy image --ignore-unfixed --severity HIGH,CRITICAL --exit-code 1 localhost:5000/app:1
  - trivy image --exit-code 1 --severity HIGH,CRITICAL --ignore-unfixed localhost:5000/app:1
  - trivy image --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 localhost:5000/app:1
pattern: '^trivy image(?=.* --severity(=| )(HIGH,CRITICAL|CRITICAL,HIGH)( |$))(?=.* --ignore-unfixed( |$))(?=.* --exit-code(=| )1( |$))( (--severity(=| )(HIGH,CRITICAL|CRITICAL,HIGH)|--ignore-unfixed|--exit-code(=| )1|-q|--quiet|--scanners(=| )vuln))+ localhost:5000/app:1$'
```

```mistakes
- **Counting findings as vulnerabilities.** One advisory can appear once per package; count unique IDs.
- **Failing the build on every finding.** Unfixed ones leave nothing to do but decide; gate on what has a fix, and triage the rest.
- **Ignoring without a date.** Give every entry in `.trivyignore` an `exp:`, and every VEX statement a reason.
- **Trusting an exit code of 0.** Check that the log detected an OS and packages.
- **Staying on an unsupported release.** Its repositories get no more fixes, and its scan may stop finding new problems.
- **Expecting Scout to use your VEX.** Pass `--vex-author` with your address, or it only trusts Docker's.
```

## Practice

```exercise
id: scan-gate
title: A gate on fixable vulnerabilities
prompt: |
  Write `gate.sh`, a script a pipeline runs as `sh gate.sh IMAGE`. It must fail, with a non-zero exit code, when the image has a HIGH or CRITICAL vulnerability that a newer package fixes, and pass otherwise.

  The checker runs it against `alpine:3.19.0`, which must fail, and against `alpine:3.22` and `debian:trixie-slim`, which must pass. Trivy's database is already downloaded, so `--skip-db-update` keeps each scan to a second or two.
file: /home/learner/lab/scan/gate.sh
lang: shell
starter: |
  #!/bin/sh
  # fails when IMAGE has a fixable HIGH or CRITICAL vulnerability
  image=$1
lint:
  - name: The script runs Trivy
    match: 'trivy\s+image'
before: |
  mkdir -p /home/learner/lab/scan
  for i in alpine:3.19.0 alpine:3.22 debian:trixie-slim; do docker pull -q $i >/dev/null; done
  trivy image -q --download-db-only
checks:
  - name: alpine:3.19.0 fails the gate
    run: sh /home/learner/lab/scan/gate.sh alpine:3.19.0 >/dev/null 2>&1 && echo passes || echo fails
    expect: fails
  - name: alpine:3.22 passes
    run: sh /home/learner/lab/scan/gate.sh alpine:3.22 >/dev/null 2>&1 && echo passes || echo fails
    expect: passes
  - name: debian:trixie-slim passes, with nothing fixable
    run: sh /home/learner/lab/scan/gate.sh debian:trixie-slim >/dev/null 2>&1 && echo passes || echo fails
    expect: passes
solution: |
  #!/bin/sh
  # fails when IMAGE has a fixable HIGH or CRITICAL vulnerability
  image=$1
  trivy image -q --skip-db-update --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$image"
```

```exercise
id: vex-apt
title: Not affected, and why
prompt: |
  A web server's image is built on `debian:trixie-slim`, and nothing in it runs `apt` once the image is built. Its scan reports CVE-2011-3374, a flaw in `apt-key`, in two packages, `apt` and `libapt-pkg7.0`.

  Complete this OpenVEX document so that Trivy, given it with `--vex`, no longer reports CVE-2011-3374, and reports everything else as before. State that both packages are not affected, with the justification that fits.

  The checker scans `debian:trixie-slim` itself, with and without the document.
file: /home/learner/lab/scan/vex.json
lang: json
starter: |
  {
    "@context": "https://openvex.dev/ns/v0.2.0",
    "@id": "https://example.com/vex/web-1",
    "author": "Platform team <platform@example.com>",
    "timestamp": "2026-09-28T12:00:00Z",
    "version": 1,
    "statements": []
  }
lint:
  - name: A statement names the CVE
    match: 'CVE-2011-3374'
before: |
  mkdir -p /home/learner/lab/scan
  docker pull -q debian:trixie-slim >/dev/null
  trivy image -q --download-db-only
checks:
  - name: The document is valid JSON with a statement for CVE-2011-3374
    run: jq -r '.statements[] | select(.vulnerability.name == "CVE-2011-3374") | .status' /home/learner/lab/scan/vex.json
    expect: not_affected
  - name: The justification fits a flaw in code that never runs
    run: jq -r '.statements[] | select(.vulnerability.name == "CVE-2011-3374") | .justification' /home/learner/lab/scan/vex.json
    match: '^(vulnerable_code_not_in_execute_path|vulnerable_code_cannot_be_controlled_by_adversary)$'
  - name: Trivy no longer reports CVE-2011-3374
    run: trivy image -q --skip-db-update --scanners vuln --vex /home/learner/lab/scan/vex.json -f json debian:trixie-slim | jq '[.Results[].Vulnerabilities[]? | select(.VulnerabilityID == "CVE-2011-3374")] | length'
    expect: "0"
  - name: Only those two findings are gone
    run: a=$(trivy image -q --skip-db-update --scanners vuln -f json debian:trixie-slim | jq '[.Results[].Vulnerabilities[]?] | length'); b=$(trivy image -q --skip-db-update --scanners vuln --vex /home/learner/lab/scan/vex.json -f json debian:trixie-slim | jq '[.Results[].Vulnerabilities[]?] | length'); echo $((a - b))
    expect: "2"
solution: |
  {
    "@context": "https://openvex.dev/ns/v0.2.0",
    "@id": "https://example.com/vex/web-1",
    "author": "Platform team <platform@example.com>",
    "timestamp": "2026-09-28T12:00:00Z",
    "version": 1,
    "statements": [
      {
        "vulnerability": { "name": "CVE-2011-3374" },
        "products": [
          { "@id": "pkg:deb/debian/apt" },
          { "@id": "pkg:deb/debian/libapt-pkg7.0" }
        ],
        "status": "not_affected",
        "justification": "vulnerable_code_not_in_execute_path",
        "impact_statement": "apt runs only while the image is built, never in the running container"
      }
    ]
  }
```

```task
id: scout-report
title: The same triage as a SARIF report
goal: |
  Docker Scout needs an account, so the report comes from Trivy, which this sandbox has. In
  `~/lab/scan`:

  - write a SARIF report of the **fixable** HIGH and CRITICAL vulnerabilities in `alpine:3.19.0`
    to `fixable.sarif.json`
  - write the distinct rule IDs that report raises, one per line, to `rules.txt`

  SARIF is the format a code-scanning dashboard reads, which is why both scanners emit it: the
  rules carry the vulnerability, the results carry where it was found.

  With a Docker account the same report is `docker scout cves --only-fixed --only-severity
  critical,high --format sarif --output FILE IMAGE`, and `docker scout quickview IMAGE` is the
  summary worth comparing against Trivy's.
setup: |
  mkdir -p /home/learner/lab/scan
  docker pull -q alpine:3.19.0 >/dev/null
  trivy image -q --download-db-only
hints:
  - "`--format sarif --output FILE`, with `--ignore-unfixed` for the fixable ones only."
  - "`--skip-db-update` keeps the scan to a second or two."
  - "`jq -r '.runs[0].results[].ruleId' fixable.sarif.json | sort -u`"
checks:
  - name: fixable.sarif.json is SARIF 2.1.0 with results
    run: jq -r '"\(.version) \(.runs[0].results | length > 0)"' /home/learner/lab/scan/fixable.sarif.json
    expect: 2.1.0 true
  - name: every result names a CVE
    run: jq -r '[.runs[0].results[].ruleId | test("^CVE-")] | all' /home/learner/lab/scan/fixable.sarif.json
    expect: "true"
  - name: rules.txt lists exactly the report's distinct rule IDs
    run: cd /home/learner/lab/scan && [ -f rules.txt ] && [ "$(sort -u rules.txt)" = "$(jq -r '.runs[0].results[].ruleId' fixable.sarif.json | sort -u)" ] && echo matches
    expect: matches
solution: |
  cd /home/learner/lab/scan
  trivy image -q --skip-db-update --severity HIGH,CRITICAL --ignore-unfixed \
    --format sarif --output fixable.sarif.json alpine:3.19.0
  jq -r '"version=\(.version) results=\(.runs[0].results|length) rules=\(.runs[0].tool.driver.rules|length)"' fixable.sarif.json
  jq -r '.runs[0].results[].ruleId' fixable.sarif.json | sort -u > rules.txt
  cat rules.txt
  cd /home/learner
```
