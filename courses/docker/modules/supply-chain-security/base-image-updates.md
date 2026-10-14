---
id: base-image-updates
title: Keeping base images current
summary: "A tag moves and a digest does not, so a Dockerfile pinned by digest builds the same image every time, and never gets another fix. Pin every image by digest, let Renovate or Dependabot move the pins in pull requests your CI checks, and make them wait a few days before proposing a release: that wait is what would have kept the hijacked Trivy images of March 2026 out."
minutes: 26
objectives:
  - Pin every image a build and a Compose file use to the digest of its index
  - Configure Renovate to pin digests, wait before proposing releases and automerge digest updates, and dry-run it locally
  - Configure Dependabot for Dockerfiles and Compose files with a cooldown
  - Explain what a release-age wait protects against, and where it has no dates to work with
sources:
  - title: "Renovate: Docker"
    url: https://docs.renovatebot.com/docker/
  - title: "Renovate: Minimum Release Age"
    url: https://docs.renovatebot.com/key-concepts/minimum-release-age/
  - title: Dependabot options reference
    url: https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference
  - title: "Trivy supply chain compromise: what Docker Hub users should know"
    url: https://www.docker.com/blog/trivy-supply-chain-compromise-what-docker-hub-users-should-know/
resources:
  - title: "Trivy ecosystem supply chain temporarily compromised"
    url: https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23
    kind: article
    note: "Aqua Security's advisory for March 2026: each affected component, its exposure window and the safe versions."
  - title: "Renovate: the local platform"
    url: https://docs.renovatebot.com/modules/platform/local/
    kind: docs
    note: "Dry runs against a folder, with no Git host."
  - title: "Renovate: the Dockerfile manager"
    url: https://docs.renovatebot.com/modules/manager/dockerfile/
    kind: reference
    note: "Every place in a Dockerfile Renovate finds an image or a version, including ARG lines and package pins."
---

## A tag moves, a digest does not

`FROM alpine:3.22` names a tag, and the registry decides what it means at each build. `3.22` is pushed again for each patch release and each rebuild, so the same commit built a month apart gets different files. A digest names content: no registry can change what `alpine@sha256:5291…` is.

A pin writes both, the tag for people and tools, and the digest for the build:

```dockerfile title="Dockerfile"
# syntax=docker/dockerfile:1@sha256:ecfaec9ed6d810b56388c508f4121597bfbba70d41a6dfeee4d8cad5f295fc32
FROM alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
COPY --from=ghcr.io/jqlang/jq:1.8.1@sha256:4f34c6d23f4b1372ac789752cc955dc67c2ae177eb1b5860b75cdc5091ce6f91 /jq /usr/local/bin/jq
CMD ["jq", "--version"]
```

Every image the build pulls gets one: the frontend in the `# syntax` line, each `FROM`, and each `COPY --from` or `RUN --mount=from=` that names an image rather than a stage. A Compose file takes the same form, `image: postgres:17.6@sha256:…`.

The digest to pin is the image index's, the one the tag points to:

```console runnable
$ docker buildx imagetools inspect alpine:3.22 --format '{{.Manifest.Digest}}'
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
$ crane digest alpine:3.22
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

Two things about a pin are never checked, and both fail silently. Both are worth doing once, because neither produces anything you would notice in a log.

**The tag.** With a digest present, pull, run and build ignore it. Take the index digests of two Alpine tags:

```console runnable
$ docker pull -q alpine:3.20 && docker image inspect --format '{{.Id}}' alpine:3.20
sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
$ docker run --rm alpine:3.20 cat /etc/alpine-release
3.20.10
$ docker run --rm alpine:3.22 cat /etc/alpine-release
3.22.6
```

Now write one tag against the other's digest and build it:

```dockerfile
FROM alpine:3.22@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
RUN cat /etc/alpine-release > /built-on
CMD ["cat", "/built-on"]
```

```console runnable
$ docker build -t pin/wrong:1 .
$ echo $?
0
$ docker run --rm pin/wrong:1
3.20.10
```

A clean build, status 0, no warning, and an image built on 3.20 by a Dockerfile that says 3.22. The tag is not consulted, so it cannot disagree — it is a comment that happens to sit in a position where it looks like an instruction. It does not even have to exist:

```console runnable
$ docker run --rm alpine:nonesuch@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc cat /etc/alpine-release
3.20.10
```

Only the tools that write pins keep the two in step, which is the real argument for letting Renovate or Dependabot edit them rather than doing it by hand. When you need to know what an image was actually built on, the layer history still has it:

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' pin/wrong:1 | tail -1
ADD alpine-minirootfs-3.20.10-aarch64.tar.gz / # buildkit
```

**The platform.** A tag points at an index, and the index lists one manifest per platform:

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' http://mirror:5000/v2/library/alpine/manifests/3.22 | jq -r '.manifests[] | select(.platform.os=="linux") | "\(.platform.architecture)\(.platform.variant // "") \(.digest)"'
amd64 sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
armv6 sha256:450c744b1ef46c709ee72b733c54813f149999273fffb17f2097f79160aba27a
armv7 sha256:947bab19f99aef448855af6d1886613d95d311a1b8bf9d32e7b329eb76ab4e44
arm64v8 sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
386 sha256:1136d3a024321ad150667cedbb3828db613d57391e471fd87af096a88e2adce5
ppc64le sha256:d3f9354d41e5bc6cd8b4e7127860553fa3c3a76369c4bedca0b01d8922b29627
riscv64 sha256:ddd567990d0fe41158fd851e03e23f1a65c60cb9dd152afe318c9476ecb85e7f
s390x sha256:5fd1c1a839a5c24fe563cb20862fca94368fa229800ad960bdc22fe166b06d6c
```

Pin one of those instead of the index, and that manifest is the only image there is. On this node, which is `aarch64`, asking for arm64 by the amd64 manifest's digest succeeds:

```console runnable
$ docker pull --platform linux/arm64 alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
Digest: sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
Status: Downloaded newer image for alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
$ docker image inspect --format '{{.Architecture}} {{.Os}}' alpine@sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
amd64 linux
$ docker image inspect --format '{{.Architecture}}' alpine:3.22
arm64
```

`--platform linux/arm64` was ignored and an amd64 image was pulled onto an arm64 machine, with a success message. A digest names content, and content has one architecture — there is nothing left for `--platform` to choose between, so the flag quietly does nothing. The last command is the comparison: pinned to the **index**, each platform still resolves to its own image.

That is why a pin written by hand from `crane digest --platform …` is a trap, and why the two commands shown earlier print the index's digest.

A pin has a cost. The image never changes, so it never gets another fix either: the scan from Scanning and triage, earlier in this module, finds the same vulnerabilities in it next year, and the ones found since. Pins have to be moved on purpose, in a commit your CI builds, tests and scans. Renovate and Dependabot write those commits.

```quiz
id: tag-and-digest
question: "A Dockerfile says `FROM alpine:3.21@sha256:d9e853e8…`, and that digest is the index of Alpine 3.20.10. What does `docker build` do?"
options:
  - "Fails: the digest does not belong to the tag"
  - "Builds on Alpine 3.21, the tag, and warns about the digest"
  - text: "Builds on Alpine 3.20.10, without a warning: with a digest present the tag is ignored"
    correct: true
  - "Builds on Alpine 3.21 if it is in the cache, otherwise on 3.20.10"
explain: "The digest decides what is pulled; the tag beside it is only read by people and by update tools. Renovate and Dependabot change both together, which is why a pin should be moved by one of them rather than by hand."
```

## When a tag turns hostile

In March 2026, the tags of a security scanner delivered malware. Attackers holding credentials left over from an earlier, incompletely contained incident at Aqua Security:

- published Trivy 0.69.4 on 19 March, and pointed `aquasec/trivy:0.69.4` and `aquasec/trivy:latest` on Docker Hub at images that stole CI secrets, cloud credentials and SSH keys
- force-pushed 76 of the 77 version tags of the `aquasecurity/trivy-action` GitHub Action to the same kind of code
- pointed `latest` at malicious content again after the first cleanup, and on 22 March pushed `0.69.5` and `0.69.6`

Docker counts any pull of those tags between 18:24 UTC on 19 March and 01:36 UTC on 23 March as affected; `0.69.3` is the last clean release. A pipeline that named `aquasec/trivy:0.69.3@sha256:…` was not affected: a digest cannot be pointed at other content. The same held for GitHub Actions pinned to a full commit SHA rather than a tag. Anyone who ran a compromised image has to treat every secret it could read as stolen, and rotate it.

A pin is half of the defence. A bot that proposes each new release the moment it appears, and merges it automatically, could have moved the pin to 0.69.4 within the hour. A wait closes that gap:

```diagram cooldown-timeline
The malicious `aquasec/trivy` tags on Docker Hub in March 2026, in UTC: each was gone before a three-day wait would have proposed it.
```

0.69.4 was deleted from Docker Hub about four hours after it appeared, and 0.69.5 and 0.69.6 about ten. A rule that proposes a release only once it is three days old would have proposed none of them. Renovate calls that wait `minimumReleaseAge`, and Dependabot `cooldown`.

```quiz
id: wait-and-hijack
question: "A pipeline copies Trivy from `aquasec/trivy:0.69.3@sha256:…`, and Renovate proposes Docker updates only once they are 3 days old. What did 19 to 23 March 2026 bring it?"
options:
  - "A pull request for 0.69.4 on 19 March, held open for 3 days"
  - "0.69.4, the next time the image was built, since Renovate only controls pull requests"
  - text: "Nothing: each malicious release was deleted before it was 3 days old, and the pin kept pulling 0.69.3"
    correct: true
  - "An automerged digest update, because digest updates skip the wait"
explain: "The digest kept every build on 0.69.3, and the wait meant no pull request was opened for a release that existed for hours. A wait delays good releases by the same few days, which is the price."
```

## Renovate

Renovate reads a repository's files, looks each dependency up in its registry, and opens a pull request for each update. For images it reads the `# syntax`, `FROM`, `COPY --from` and `RUN --mount=from=` lines of Dockerfiles and the `image:` keys of Compose files, among many other formats. It runs as a GitHub app, in CI or as a container, against GitHub, GitLab, Bitbucket, Azure DevOps and more. Its configuration is `renovate.json` at the root of the repository:

```json title="renovate.json"
{
  "$schema": "https://docs.renovatebot.com/renovate-schema.json",
  "extends": ["config:recommended", "docker:pinDigests"],
  "packageRules": [
    {
      "matchDatasources": ["docker"],
      "minimumReleaseAge": "3 days"
    }
  ]
}
```

- `config:recommended` is Renovate's default set of rules. `config:best-practices` adds `docker:pinDigests`, pins GitHub Actions to commit SHAs, and more.
- `docker:pinDigests` adds the digest to every image that has none, in one pull request.
- Each `packageRules` entry applies its settings to the updates its `match…` keys select, and needs at least one of them.

Renovate proposes three kinds of change to an image:

| Update | What changes | Example |
| --- | --- | --- |
| `pinDigest` | the digest is added, the tag stays | `alpine:3.22` to `alpine:3.22@sha256:5291…` |
| `digest` | the tag was pushed again: new digest, same tag | `alpine:3.21@sha256:21dc…` to `alpine:3.21@sha256:ce64…` |
| `patch`, `minor`, `major` | a newer tag, and its digest | `alpine:3.22` to `alpine:3.24`, `postgres:17.6` to `postgres:18.6` |

It keeps a tag's precision and suffix: `3.22` is offered `3.24`, never `3.24.1`, and `1.24-alpine` is offered `1.27-alpine`, never `1.27`. A digest update keeps the version and brings only the rebuild, which makes it the change to automerge: a rule with `"matchUpdateTypes": ["digest", "pinDigest"]` and `"automerge": true` merges those once your checks pass, and leaves new versions for review.

### A dry run on your machine

The `local` platform runs Renovate against the current folder, with no Git host: it only looks updates up and changes nothing. That is how to test a configuration. With debug logs as JSON, `jq` pulls out what it would propose:

```console runnable
$ docker run --rm -v "$PWD:/usr/src/app" -w /usr/src/app \
    -e LOG_LEVEL=debug -e LOG_FORMAT=json \
    renovate/renovate:44.116.1 --platform=local > renovate.log
$ jq -r 'select(.msg == "packageFiles with updates") | .config[][].deps[] | .depName as $d
    | .updates[] | "\($d) \(.updateType) \(.newValue)\(if .pendingChecks then " (waiting)" else "" end)"' renovate.log
postgres minor 17.11 (waiting)
postgres major 18.6 (waiting)
postgres pinDigest 17.6 (waiting)
docker/dockerfile pinDigest 1
alpine minor 3.24
alpine pinDigest 3.22
ghcr.io/jqlang/jq patch 1.8.2
ghcr.io/jqlang/jq pinDigest 1.8.1
```

That is the configuration above on the app from this lesson's practice, with a Compose file that adds `postgres:17.6`. The image is large, about 415 MB, so the first pull takes a few minutes. It also carries `renovate-config-validator`, which catches misspelt options and wrong types before Renovate ever runs:

```console runnable
$ docker run --rm -v "$PWD:/usr/src/app" -w /usr/src/app \
    --entrypoint renovate-config-validator renovate/renovate:44.116.1 --strict
 INFO: Validating renovate.json
ERROR: Found errors in configuration
       …
           "message": "Configuration option `packageRules[1].automerge` should be boolean. Found: \"yes\" (string)"
       …
           "message": "Invalid configuration option: packageRules[0].matchDatasource"
```

`--strict` also fails a configuration that still uses names Renovate would migrate, such as `config:base` or `stabilityDays`, the old name of `minimumReleaseAge`.

### Where the wait has no dates

The postgres updates above are all waiting, however old they are. A wait needs the date each release appeared, and Renovate takes it only from the registry, since a date inside an image is written by its publisher, who could backdate it:

- **Docker Hub** gives the time a tag was last pushed. A tag pushed again starts its wait again.
- **Other registries**, such as ghcr.io, Quay and ECR, give none, and neither does a tag like `latest`, which is not a version.
- **Docker Hub without a login** gives dates only for the first 1,000 tags of a repository. For `postgres` it refuses the 11th page of 100 with `pagination offset too large for anonymous requests; sign in to page further`, and Renovate lists its tags without their dates.

Since Renovate 42, an update without a date waits for ever, and the log says so: `Marking 6 release(s) as pending, as they do not have a releaseTimestamp and we're running with minimumReleaseAgeBehaviour=timestamp-required`. Give Renovate a Docker Hub login in its `hostRules`, and for registries that give no dates at all, decide explicitly: `"minimumReleaseAgeBehaviour": "timestamp-optional"` in a rule that matches them lets their updates through with no wait. That is what brought `ghcr.io/jqlang/jq` 1.8.2 through above, with `"matchPackageNames": ["ghcr.io/**"]`: two stars, since `ghcr.io/*` matches only names with one part after the host, and leaves `jqlang/jq` waiting.

### Versions in ARG lines

A tool downloaded in a `RUN` step has a version but no image. The `customManagers:dockerfileVersions` preset reads a `# renovate:` comment above an `ARG` or `ENV` whose name ends in `_VERSION`, and updates the value:

```dockerfile
# renovate: datasource=github-releases depName=aquasecurity/trivy
ARG TRIVY_VERSION=0.69.3
RUN wget -qO- "https://github.com/aquasecurity/trivy/releases/download/v${TRIVY_VERSION}/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" \
  | tar -xz -C /usr/local/bin trivy
```

GitHub's datasources need a GitHub token: a dry run without one skips the line with `github-token-required`. Pin the download's content too, with `ADD --checksum` or a build policy, as Build policies in this module showed.

```quiz
id: no-dates
question: "Renovate is set to wait 3 days for every Docker update. It has never proposed anything for `ghcr.io/acme/tool:2.1`, although 2.2 came out a month ago. Why?"
options:
  - "ghcr.io needs a login before Renovate can list its tags"
  - text: "ghcr.io gives no release dates, and Renovate holds an update without a date for ever unless a rule sets `minimumReleaseAgeBehaviour` to `timestamp-optional`"
    correct: true
  - "`docker:pinDigests` stops version updates until the image is pinned"
  - "Renovate only updates images from Docker Hub"
explain: "Renovate 42 and later treat a release with no date as never old enough. For registries with no dates, choose explicitly: a rule matching `ghcr.io/**` with `timestamp-optional` lets their updates through, without the wait."
```

## Dependabot

Dependabot is GitHub's, built into every repository there. Its configuration is `.github/dependabot.yml`, with an entry for each ecosystem:

```yaml title=".github/dependabot.yml"
version: 2
updates:
  - package-ecosystem: docker
    directory: /
    schedule:
      interval: weekly
    cooldown:
      default-days: 3
  - package-ecosystem: docker-compose
    directories: ["/", "/services/*"]
    schedule:
      interval: weekly
    groups:
      compose-images:
        patterns: ["*"]
    ignore:
      - dependency-name: postgres
        update-types: ["version-update:semver-major"]
```

- `docker` reads Dockerfiles, and Kubernetes manifests and Helm charts in the same folders; `docker-compose` reads Compose files. `directories` takes a list, with globs.
- `cooldown` waits a number of days before proposing a new version, from the date Docker Hub gives. On GitHub.com Dependabot waits 3 days even with no `cooldown`, and security updates never wait. For Docker only `default-days` applies, not the `semver-…-days` keys.
- `groups` puts the matching updates in one pull request, and `ignore` with `update-types` skips a kind of update for one image.

It differs from Renovate where the choices above matter:

| | Renovate | Dependabot |
| --- | --- | --- |
| Adds digests to images that have none | yes, with `docker:pinDigests` | no: it updates digests that are already there, with their tags |
| Wait | `minimumReleaseAge`, none by default | `cooldown`, 3 days by default on GitHub.com |
| A release with no date | held, until you choose otherwise | proposed, with a `cooldown_date_unavailable` warning |
| Automerge | the `automerge` option | none of its own: a workflow turns on GitHub's auto-merge |
| Where it runs | anywhere, including a local dry run | on GitHub |

```command
id: index-digest
question: "Print only the digest of the index that `alpine:3.22` points to, with Buildx."
accept:
  - docker buildx imagetools inspect alpine:3.22 --format '{{.Manifest.Digest}}'
  - docker buildx imagetools inspect --format '{{.Manifest.Digest}}' alpine:3.22
  - docker buildx imagetools inspect alpine:3.22 --format "{{.Manifest.Digest}}"
  - docker buildx imagetools inspect --format "{{.Manifest.Digest}}" alpine:3.22
pattern: '^docker buildx imagetools inspect (alpine:3\.22 --format(=| )(''|")\{\{ ?\.Manifest\.Digest ?\}\}\3|--format(=| )(''|")\{\{ ?\.Manifest\.Digest ?\}\}\5 alpine:3\.22)$'
```

```mistakes
- **Pinning a platform's manifest.** Every platform then gets that one image; pin the index's digest.
- **Changing the tag and not the digest.** The build keeps the old image, with no warning.
- **Pins nobody moves.** The image stops getting fixes; let a bot propose the updates.
- **Forgetting the `# syntax` line and `COPY --from`.** They pull images too.
- **Automerging new versions.** Keep automerge to digest updates, and review the rest.
- **A wait with no dates.** Renovate holds such updates for ever, and Dependabot lets them straight through.
- **`ghcr.io/*` in `matchPackageNames`.** One star stops at a slash; `ghcr.io/**` matches every image there.
```

## Practice

```task
id: pin-everything
title: Every image, pinned
goal: |
  The button below writes a small app to `~/lab/updates`: a `Dockerfile` that uses three images, and a `compose.yaml` that runs it beside PostgreSQL.

  Pin every image the two files name to the digest of the index its tag points to now, and keep each tag. The image must still build.
setup: |
  mkdir -p /home/learner/lab/updates && cd /home/learner/lab/updates
  cat > Dockerfile <<'EOF'
  # syntax=docker/dockerfile:1
  FROM alpine:3.22
  COPY --from=ghcr.io/jqlang/jq:1.8.1 /jq /usr/local/bin/jq
  CMD ["jq", "--version"]
  EOF
  cat > compose.yaml <<'EOF'
  services:
    app:
      build: .
    db:
      image: postgres:17.6
      environment:
        POSTGRES_PASSWORD: example
  EOF
hints:
  - "`crane digest IMAGE:TAG` prints the digest of the index the tag points to."
  - "The Dockerfile names three images: the frontend in the `# syntax` line, the `FROM` and the `COPY --from`."
checks:
  - name: Four images carry a tag and a digest
    run: 'cd /home/learner/lab/updates && n=0; grep -qE ''^# syntax=docker/dockerfile:1@sha256:[0-9a-f]{64}$'' Dockerfile && n=$((n+1)); grep -qE ''^FROM alpine:3\.22@sha256:[0-9a-f]{64}$'' Dockerfile && n=$((n+1)); grep -qE -- ''--from=ghcr\.io/jqlang/jq:1\.8\.1@sha256:[0-9a-f]{64} '' Dockerfile && n=$((n+1)); yq ''.services.db.image'' compose.yaml | grep -qE ''^postgres:17\.6@sha256:[0-9a-f]{64}$'' && n=$((n+1)); echo "$n of 4 pinned"'
    expect: 4 of 4 pinned
  - name: Each digest is its tag's index today
    run: 'cd /home/learner/lab/updates && bad=""; for ref in $(grep -oE ''(docker/dockerfile:1|alpine:3\.22|ghcr\.io/jqlang/jq:1\.8\.1)@sha256:[0-9a-f]{64}'' Dockerfile) $(yq ''.services.db.image'' compose.yaml); do [ "$(crane digest "${ref%@*}" 2>/dev/null)" = "${ref#*@}" ] || bad="$bad ${ref%@*}"; done; echo "${bad:-all current}"'
    expect: all current
  - name: The Compose file is still valid
    run: 'cd /home/learner/lab/updates && docker compose config -q 2>&1 && echo valid'
    expect: valid
  - name: The image builds, with jq 1.8.1
    run: 'cd /home/learner/lab/updates && docker build -q -t lab/updates . >/dev/null 2>&1 && docker run --rm lab/updates'
    expect: jq-1.8.1
solution: |
  cd /home/learner/lab/updates
  pin() { printf '%s@%s' "$1" "$(crane digest "$1")"; }
  sed -i -e "s|^# syntax=docker/dockerfile:1\$|# syntax=$(pin docker/dockerfile:1)|" \
    -e "s|^FROM alpine:3.22\$|FROM $(pin alpine:3.22)|" \
    -e "s|--from=ghcr.io/jqlang/jq:1.8.1 |--from=$(pin ghcr.io/jqlang/jq:1.8.1) |" Dockerfile
  yq -i ".services.db.image = \"$(pin postgres:17.6)\"" compose.yaml
  cat Dockerfile compose.yaml
  cd /home/learner
```

```exercise
id: renovate-config
title: A Renovate configuration
prompt: |
  Write the `renovate.json` for the app in `~/lab/updates`, so that Renovate:

  - starts from `config:recommended`, and pins every Docker image by digest
  - proposes a Docker update only once it is 3 days old
  - lets updates for images from `ghcr.io`, which gives no release dates, through without that wait, instead of holding them for ever
  - automerges digest updates and new digest pins, and nothing else

  The checks read the file with `jq`. To see what Renovate itself makes of it, run the dry run and the validator from the lesson in that folder.
file: /home/learner/lab/updates/renovate.json
lang: json
starter: |
  {
    "$schema": "https://docs.renovatebot.com/renovate-schema.json",
    "extends": ["config:recommended"],
    "packageRules": []
  }
hints:
  - "`docker:pinDigests` pins every Docker image. Each `packageRules` entry needs a `match…` key, such as `matchDatasources`, `matchPackageNames` or `matchUpdateTypes`."
  - "In `matchPackageNames`, `ghcr.io/**` selects every image from ghcr.io, and `minimumReleaseAgeBehaviour` decides what happens to a release with no date."
setup: |
  mkdir -p /home/learner/lab/updates
before: |
  mkdir -p /home/learner/lab/updates
checks:
  - name: It starts from config:recommended
    run: 'cd /home/learner/lab/updates && jq -e ''(.extends // []) | index("config:recommended") or index("config:best-practices")'' renovate.json >/dev/null 2>&1 && echo recommended || echo missing'
    expect: recommended
  - name: Docker images are pinned by digest
    run: 'cd /home/learner/lab/updates && jq -e ''((.extends // []) | index("docker:pinDigests") or index("config:best-practices")) or .pinDigests == true or any(.packageRules[]?; .pinDigests == true and ((.matchDatasources // []) | index("docker")))'' renovate.json >/dev/null 2>&1 && echo pinned || echo "not pinned"'
    expect: pinned
  - name: Docker updates wait 3 days
    run: 'cd /home/learner/lab/updates && jq -e ''def three: type == "string" and test("^\\s*(3\\s*(d|days?)|72\\s*(h|hours?))\\s*$"); (.minimumReleaseAge | three) or any(.packageRules[]?; (.minimumReleaseAge | three) and ((.matchDatasources // []) | index("docker")))'' renovate.json >/dev/null 2>&1 && echo "3 days" || echo "no wait"'
    expect: 3 days
  - name: Only ghcr.io images skip the wait
    run: 'cd /home/learner/lab/updates && jq -r ''def re: if startswith("/") then (.[1:] | sub("/[a-z]*$"; "")) else "^" + (gsub("\\."; "\\.") | gsub("\\*\\*"; "\u0001") | gsub("\\*"; "[^/]*") | gsub("\u0001"; ".*")) + "$" end; def selects($n): (.matchPackageNames // []) + (.matchDepNames // []) | any(.[]; re as $r | $n | test($r)); def ghcr: selects("ghcr.io/jqlang/jq") and (selects("alpine") | not) and (selects("postgres") | not); [.packageRules[]? | select(.minimumReleaseAgeBehaviour == "timestamp-optional")] as $o | if .minimumReleaseAgeBehaviour == "timestamp-optional" then "every registry" elif ($o | length) == 0 then "not set" elif all($o[]; ghcr) then "only ghcr.io" else "not only ghcr.io" end'' renovate.json 2>&1'
    expect: only ghcr.io
  - name: Only digest updates are automerged
    run: 'cd /home/learner/lab/updates && jq -r ''(.extends // []) as $e | [.packageRules[]? | select(.automerge == true)] as $r | ([$r[].matchUpdateTypes[]?] + (if .digest.automerge == true or ($e | index("default:automergeDigest") or index(":automergeDigest")) then ["digest"] else [] end) + (if .pinDigest.automerge == true then ["pinDigest"] else [] end)) as $got | if .automerge == true or any($e[]; test("automerge") and (test("[Dd]igest") | not)) then "automerges more" elif any($r[]; ((.matchUpdateTypes // []) | length) == 0 or ((.matchUpdateTypes - ["digest", "pinDigest"]) | length) > 0) then "automerges more" elif ($got | index("digest")) and ($got | index("pinDigest")) then "digests only" else "not automerged" end'' renovate.json 2>&1'
    expect: digests only
solution: |
  {
    "$schema": "https://docs.renovatebot.com/renovate-schema.json",
    "extends": ["config:recommended", "docker:pinDigests"],
    "packageRules": [
      {
        "description": "Wait until a Docker update is 3 days old",
        "matchDatasources": ["docker"],
        "minimumReleaseAge": "3 days"
      },
      {
        "description": "ghcr.io gives no release dates: do not hold its updates for ever",
        "matchDatasources": ["docker"],
        "matchPackageNames": ["ghcr.io/**"],
        "minimumReleaseAgeBehaviour": "timestamp-optional"
      },
      {
        "matchDatasources": ["docker"],
        "matchUpdateTypes": ["digest", "pinDigest"],
        "automerge": true
      }
    ]
  }
```

```exercise
id: dependabot-config
title: The same with Dependabot
prompt: |
  The team also keeps the app on GitHub, with Dependabot. Write its `.github/dependabot.yml` so that Dependabot:

  - updates the images in the `Dockerfile` and in `compose.yaml`, both at the root of the repository
  - checks once a week
  - proposes a new version only once it is 7 days old
  - puts all of the Dockerfile's updates in one pull request
  - never proposes a new major version of `postgres`
file: /home/learner/lab/updates/.github/dependabot.yml
lang: yaml
starter: |
  version: 2
  updates: []
hints:
  - "One entry for `docker` and one for `docker-compose`, each with `directory: /`."
  - "`cooldown` takes `default-days`; `ignore` takes a `dependency-name` and `update-types`, such as `version-update:semver-major`."
setup: |
  mkdir -p /home/learner/lab/updates/.github
before: |
  mkdir -p /home/learner/lab/updates/.github
checks:
  - name: Dockerfile and Compose images, at the root
    run: 'cd /home/learner/lab/updates && yq -o=json . .github/dependabot.yml 2>/dev/null | jq -r ''def at_root: .directory == "/" or ((.directories // []) | index("/")); if .version != 2 then "not version 2" elif ([.updates[]? | select(.["package-ecosystem"] == "docker" and at_root)] | length) == 1 and ([.updates[]? | select(.["package-ecosystem"] == "docker-compose" and at_root)] | length) == 1 then "both" else "not both" end'''
    expect: both
  - name: Every entry checks weekly and waits 7 days
    run: 'cd /home/learner/lab/updates && yq -o=json . .github/dependabot.yml 2>/dev/null | jq -r ''if (.updates | length) > 0 and all(.updates[]; .schedule.interval == "weekly" and .cooldown["default-days"] == 7) then "weekly, 7 days" else "not every entry" end'''
    expect: weekly, 7 days
  - name: The Dockerfile's updates are grouped
    run: 'cd /home/learner/lab/updates && yq -o=json . .github/dependabot.yml 2>/dev/null | jq -r ''if any(.updates[]? | select(.["package-ecosystem"] == "docker"); (.groups // {}) | to_entries | any(.[]; (.value.patterns // []) | index("*"))) then "grouped" else "not grouped" end'''
    expect: grouped
  - name: No major postgres updates from Compose
    run: 'cd /home/learner/lab/updates && yq -o=json . .github/dependabot.yml 2>/dev/null | jq -r ''if any(.updates[]? | select(.["package-ecosystem"] == "docker-compose"); any(.ignore[]?; .["dependency-name"] == "postgres" and ((.["update-types"] // []) | index("version-update:semver-major")))) then "ignored" else "not ignored" end'''
    expect: ignored
solution: |
  version: 2
  updates:
    - package-ecosystem: docker
      directory: /
      schedule:
        interval: weekly
      cooldown:
        default-days: 7
      groups:
        dockerfile-images:
          patterns: ["*"]
    - package-ecosystem: docker-compose
      directory: /
      schedule:
        interval: weekly
      cooldown:
        default-days: 7
      ignore:
        - dependency-name: postgres
          update-types: ["version-update:semver-major"]
```
