---
id: build-policies
title: Build policies
summary: "A build pulls in more than its context: base images, the Dockerfile frontend, downloads and Git repositories. A build policy is a Rego file next to the Dockerfile, and Buildx checks every one of those inputs against it before a step runs. Allow only approved base images pinned by digest, pin a download's content, see what a policy sees with policy eval, test it with policy test, and apply one from CI that a repository cannot switch off."
minutes: 28
objectives:
  - Write a Dockerfile.rego that allows only approved inputs, with messages that say why
  - Read what a policy sees for an input with docker buildx policy eval
  - Pin base images and downloads by digest and checksum from a policy
  - Test a policy with docker buildx policy test, and apply one from CI
sources:
  - title: Validating build inputs with policies
    url: https://docs.docker.com/build/policies/
  - title: "Build policies: input reference"
    url: https://docs.docker.com/build/policies/inputs/
  - title: Test build policies
    url: https://docs.docker.com/build/policies/testing/
resources:
  - title: "Rego: the policy language"
    url: https://www.openpolicyagent.org/docs/policy-language
    kind: reference
    note: "Open Policy Agent's language, which build policies are written in: rules, sets, iteration and the built-in functions."
  - title: "Example build policies"
    url: https://docs.docker.com/build/policies/examples/
    kind: docs
    note: "Policies to adapt: approved registries, signed Git tags, DHI-only bases and more."
---

## What a build takes in

A build reads its inputs before it runs a single step:

| In the Dockerfile | Input | A policy sees it as |
| --- | --- | --- |
| `# syntax=docker/dockerfile:1` | the frontend image that reads the Dockerfile | `input.image` |
| `FROM alpine:3.22`, `COPY --from=busybox:1.37` | images | `input.image` |
| `ADD https://example.com/app.tar.gz /` | a download | `input.http` |
| `ADD https://github.com/org/repo.git#v1.0 /src` | a Git repository | `input.git` |
| the Dockerfile and the build context | local files | `input.local` |

A stage name, as in `FROM base` or `COPY --from=build`, is not an input: it names a stage of the same Dockerfile.

`ADD --checksum` pins one download and a digest pins one image, where the Dockerfile's author thought of it. A **build policy** checks every input, every time, before the build starts. Policies are experimental and need Buildx 0.31 or later with a BuildKit that supports them; the sandbox has Buildx 0.37 and Docker Engine 29's BuildKit 0.33.

```diagram policy-check
```

## A first policy

Policies are written in Rego, Open Policy Agent's language. Next to this Dockerfile:

```dockerfile title="Dockerfile"
FROM alpine:3.22
RUN echo hello
```

put `Dockerfile.rego`:

```rego title="Dockerfile.rego"
package docker

default allow := false

allow if input.local

allow if input.image.fullRepo == "docker.io/library/alpine"

decision := {"allow": allow}
```

- `package docker` starts every build policy.
- `default allow := false` refuses an input unless a rule allows it.
- Each `allow if …` is one way to be allowed. An input needs only one of them; the conditions inside one rule, written in `{ }` over several lines, must all hold.
- `input` is the one input being checked. `input.local` is there for local files: without that rule, Buildx cannot read the Dockerfile itself.
- `decision` is what Buildx reads.

Buildx finds the policy by the Dockerfile's name, `app.Dockerfile.rego` for `app.Dockerfile`, in the same folder, and loads it with no flag:

```console runnable
$ docker build -q .
sha256:ce30adb8f13a8f848d8da4f52e01ac17198f4ae9cef067522243bcee8d120a70
$ sed -i 's/alpine:3.22/busybox:1.37/' Dockerfile
$ docker build -q .
ERROR: failed to build: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

A message saying why helps whoever hits it. `deny_msg` collects them; each rule that matches adds one:

```rego
deny_msg contains msg if {
  not allow
  input.image
  msg := sprintf("%s is not an approved base image", [input.image.fullRepo])
}

decision := {"allow": allow, "deny_msg": deny_msg}
```

The message now comes first, above the error and the Dockerfile line it is about:

```console runnable
$ docker build -q .
Policy: docker.io/library/busybox is not an approved base image
Dockerfile:1
--------------------
   1 | >>> FROM busybox:1.37
```

and `--progress=plain` shows every input's decision, in the order they were checked:

```console runnable
$ docker build --progress=plain . 2>&1 | grep -iE 'checking policy|policy decision|approved'
#1 0.000 checking policy for source local://dockerfile
#1 0.003 policy decision for source local://dockerfile: ALLOW
#1 0.008 checking policy for source docker-image://docker.io/library/busybox:1.37 (linux/arm64)
#1 0.011 policy decision for source docker-image://docker.io/library/busybox:1.37 (linux/arm64): DENY
#1 0.011  - docker.io/library/busybox is not an approved base image
```

The Dockerfile is checked first, and allowed by the `input.local` rule; the base image is checked next, in milliseconds, and refused. Nothing was pulled and no step ran.

## What a policy sees

`docker buildx policy eval SOURCE` checks one source against the `Dockerfile.rego` in the current folder, without a build. It prints nothing and exits 0 if the source is allowed, and prints `ERROR: policy denied:` with the messages, exit code 1, if not. `--print` shows the input instead:

```console runnable
$ docker buildx policy eval --print docker-image://alpine:3.22
INFO: unresolved fields: image.checksum, image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
{
  "image": {
    "ref": "docker.io/library/alpine:3.22",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "tag": "3.22",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
```

Compare repositories with `fullRepo`. `repo` drops `docker.io/library/` for Docker Hub's official images but keeps the host for everything else:

```console runnable
$ docker buildx policy eval --print docker-image://alpine:3.22 | jq -c '.image | {ref, host, repo, fullRepo}'
{"ref":"docker.io/library/alpine:3.22","host":"docker.io","repo":"alpine","fullRepo":"docker.io/library/alpine"}
$ docker buildx policy eval --print docker-image://localhost:5000/lab/base:1 | jq -c '.image | {ref, host, repo, fullRepo}'
{"ref":"localhost:5000/lab/base:1","host":"localhost:5000","repo":"localhost:5000/lab/base","fullRepo":"localhost:5000/lab/base"}
```

For `alpine` the two differ; for anything else they are the same string. A rule written against `repo` therefore means something different depending on where the image came from, which is why every rule on this page uses `fullRepo`.

The fields a reference cannot tell are **unresolved**, and cost nothing until a rule needs one. Buildx evaluates the policy with what it has; when the decision depends on a missing field, it fetches it, the manifest for `checksum` or the attestations for `hasProvenance`, and evaluates again. `--fields` fetches them for `--print`:

```console runnable
$ docker buildx policy eval --print --fields image.checksum,image.hasProvenance docker-image://alpine:3.22
…
    "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
    "createdTime": "2026-09-17T20:37:30Z",
    "env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "workingDir": "/",
    "hasProvenance": true
```

`input.env` describes the build rather than the input: `filename`, `target` from `--target`, and `args` from `--build-arg`, so a rule can be stricter for `--target release`. A build with `--policy log-level=debug --progress=plain` prints the full input of every source it checks.

## Rules worth having

**Pinned base images.** `input.image.isCanonical` is true when the reference carries a digest, `alpine:3.22@sha256:…` included. `input.image.checksum == "sha256:…"` checks the digest the reference resolves to, however the Dockerfile wrote it.

**A list kept as data.** `load_json` reads a JSON file next to the policy, and `in` looks a value up in a list:

```rego
approved := load_json("approved.json")

allow if input.image.fullRepo in approved.images
```

```console runnable
$ cat approved.json
{"images": ["docker.io/library/alpine", "localhost:5000/lab/base"]}
$ docker buildx policy eval docker-image://localhost:5000/lab/base:1
$ echo $?
0
$ docker buildx policy eval docker-image://busybox:1.37
ERROR: policy denied: docker.io/library/busybox is not in approved.json
$ echo $?
1
```

Nothing printed and exit 0 for the allowed one: `policy eval` is quiet on success, which is what makes it usable in a script. The list is now a file a security team can own, reviewed on its own, while the policy that reads it stays unchanged.

**Downloads by content.** `input.http` has `url`, `schema`, `host` and `path`, and `checksum`: the SHA-256 of the file, which Buildx **downloads to find out** (the debug output says `resolve missing fields [http.checksum]`). So `input.http.checksum != ""` holds for every download, with or without `--checksum` in the Dockerfile. To pin a download, compare it with a value:

```rego
allow if {
  input.http.url == "https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum"
  input.http.checksum == "sha256:7afe82db69953c3844f76189a4e0f6b04fb70c11b58d7615d4637ca0054fe6fb"
}
```

Both halves of that are worth watching happen. First, what `checksum` is — the file's real hash, which Buildx went and fetched:

```console runnable
$ sha256sum srv/app.txt
4f7ea4f0aaa876f49229356554eb4e7b1cf1ebe4acd98f4dccd4dbaf46572af1  srv/app.txt
$ docker buildx policy eval --print --fields http.checksum http://127.0.0.1:8291/app.txt
{
  "http": {
    "url": "http://127.0.0.1:8291/app.txt",
    "schema": "http",
    "host": "127.0.0.1:8291",
    "path": "/app.txt",
    "checksum": "sha256:4f7ea4f0aaa876f49229356554eb4e7b1cf1ebe4acd98f4dccd4dbaf46572af1"
  }
}
```

So the rule `input.http.checksum != ""` is satisfied by every reachable URL. Change the file behind it and nothing changes:

```console runnable
$ docker buildx policy eval http://127.0.0.1:8291/app.txt
$ echo $?
0
$ sha256sum srv/app.txt
40e6be3b9916d704a855155c8ee5bcdd6833089e78db336c1bcc32278af6e269  srv/app.txt
$ docker buildx policy eval http://127.0.0.1:8291/app.txt
$ echo $?
0
```

Different content, same verdict. A rule that only asks whether a checksum exists has checked that the URL answers, nothing more.

Compared with a value, the same field does the job:

```console runnable
$ docker buildx policy eval http://127.0.0.1:8291/app.txt
$ echo $?
0
$ printf 'release-3-changed-again\n' > srv/app.txt
$ docker buildx policy eval http://127.0.0.1:8291/app.txt
ERROR: policy denied
$ echo $?
1
```

The second run refuses, with no `--checksum` in the Dockerfile and nothing changed but the bytes at the URL. `ERROR: policy denied` carries no explanation because this policy has no `deny_msg` — worth adding one before anybody else meets it.

**The frontend.** `# syntax=docker/dockerfile:1` makes BuildKit pull `docker/dockerfile:1` to read the Dockerfile, and that pull is checked like any other. A policy that allows only base images stops such a build before the Dockerfile is even parsed:

```console runnable
$ head -2 Dockerfile
# syntax=docker/dockerfile:1
FROM alpine:3.22
$ docker build -q .
Policy: docker.io/docker/dockerfile is not an approved base image
Dockerfile:1
--------------------
```

`alpine` is allowed and never got looked at. Add one line to the policy and the same build runs:

```rego
allow if input.image.fullRepo == "docker.io/docker/dockerfile"
```

```console runnable
$ docker build -q .
sha256:0cb888ec3a3a9fda5752a7ba4e6ea2d715e88a159bc0f7ab5019af19101cd554
```

Allow it by name, or pin it by digest — and note that pinning the frontend by digest means updating the policy whenever the frontend is updated, which is the trade every pin makes.

**Provenance and signatures.** `input.image.hasProvenance` is true for Docker Official Images such as `alpine`, which carry attestations. `input.image.signatures` lists the signatures on an image's attestations, the kind Docker's GitHub Actions builder and Docker Hardened Images add, with an `isDHI` field. Images signed the older cosign way, with `sha256-….sig` tags, show neither: `cgr.dev/chainguard/static` has no `hasProvenance` and no `signatures` here.

> [!WARNING]
> In BuildKit 0.33, the sandbox's version, a rule that reads `hasProvenance` or `signatures` for an image that is a single manifest rather than an index, such as one pushed with `--provenance=false`, crashes BuildKit, and with the default builder the Docker daemon with it. Images pushed with attestations are always indexes, and so are the official images.

```quiz
id: checksum-nonempty
question: "A policy is meant to refuse any `ADD https://…` without `--checksum`, with the rule `allow if { input.http.schema == \"https\"; input.http.checksum != \"\" }`. What does it do?"
options:
  - "Refuses downloads without `--checksum`, as intended"
  - text: "Allows every HTTPS download: Buildx downloads the file to fill in `checksum`, so it is never empty"
    correct: true
  - "Refuses every download: `checksum` is only known after the build"
  - "Fails to load: `checksum` is not a field of `input.http`"
explain: "`input.http.checksum` is the file's SHA-256, resolved by fetching it when a rule needs it. Compare it with the value you expect instead: the policy then pins the content itself."
```

```quiz
id: syntax-frontend
question: "A policy allows local inputs and `docker.io/library/alpine` only. The Dockerfile starts with `# syntax=docker/dockerfile:1` and then `FROM alpine:3.22`. What happens?"
options:
  - "The build succeeds: comments are not inputs"
  - "The build succeeds, with a warning about the frontend"
  - text: "The build fails before the Dockerfile is parsed: the frontend image `docker.io/docker/dockerfile:1` is an input, and the policy refuses it"
    correct: true
  - "The build fails at the `FROM` line"
explain: "BuildKit pulls the frontend named by `# syntax` to read the Dockerfile, and the policy checks that pull like any `FROM`. Allow `docker.io/docker/dockerfile`, or leave the line out to use the frontend built into BuildKit."
```

## Testing a policy

A policy is code, and a wrong one either stops every build or lets everything through. Tests go in `*_test.rego` files next to it, in the same package; each `test_` rule gives the policy an input with `with input as` and states the decision:

```rego title="Dockerfile_test.rego"
package docker

test_pinned_alpine if {
  decision.allow with input as {"image": {"ref": "docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8", "fullRepo": "docker.io/library/alpine", "isCanonical": true}}
}

test_tag_only if {
  not decision.allow with input as {"image": {"ref": "docker.io/library/alpine:3.22", "fullRepo": "docker.io/library/alpine", "tag": "3.22"}}
}
```

```console runnable
$ docker buildx policy test .
test_pinned_alpine: PASS (allow=true)
test_tag_only: PASS (allow=false)
```

A failing test prints the input, the decision and the fields the policy read that the input lacks, and the command exits 1. Here a third test was added that forgot `isCanonical`:

```console runnable
$ docker buildx policy test .
test_forgot_isCanonical: FAIL (allow=false)
input:
{
  "image": {
    "ref": "docker.io/library/alpine",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
decision:
{
  "allow": false
}
missing_input: input.image.isCanonical, input.local
$ echo $?
1
test_pinned_alpine: PASS (allow=true)
test_tag_only: PASS (allow=false)
```

`missing_input` is the line to read: the policy asked for `input.image.isCanonical` and the test did not say. Note what the printed input holds, though — that test wrote only `{"image": {"fullRepo": "docker.io/library/alpine"}}`, and `ref`, `host`, `repo`, `platform`, `os` and `arch` are all there. Buildx fills in whatever it can derive from a reference, so a test input is not *only* what you write in it; it is what you write plus what follows from it. Anything that does not follow from a reference — `isCanonical`, `checksum`, `hasProvenance` — has to be written, and `missing_input` names each one the rules tried to read.

`--run pinned` runs only tests whose names contain `pinned`, which is how you work on one rule without reading three screens of output:

```console runnable
$ docker buildx policy test --run pinned .
test_pinned_alpine: PASS (allow=true)
$ echo $?
0
```

## Applying a policy in CI

A `Dockerfile.rego` in the repository advises; it does not enforce. Anyone can delete it or edit it, and `--policy disabled=true` builds without any policy. What must hold for releases belongs to the pipeline that builds them:

```sh
# the release policy, from a repository the application's developers cannot change
cp -r ../release-policy .policy
docker buildx build --policy reset=true,filename=.policy/release.rego .
```

- `reset=true` ignores the repository's `Dockerfile.rego` and uses only the files named with `filename=`. Without it, both have to allow each input.
- `filename=` is relative to the **build context** and cannot leave it: `/etc/policy.rego` or `../policy.rego` fails with `invalid argument`. Copy the file into the context first.
- `strict=true` fails the build only when the builder cannot evaluate policies at all. A build with no policy file anywhere still succeeds with it.

Each of those is one command. With a `Dockerfile.rego` in the repository that refuses everything, and a release policy that allows this build:

```console runnable
$ docker build --policy filename=.policy/release.rego -q .
Policy: the repository policy refuses everything
ERROR: failed to build: failed to solve: failed to read dockerfile: failed to load LLB: error evaluating the source policy: source "local://dockerfile" not allowed by policy: action DENY
$ docker build --policy reset=true,filename=.policy/release.rego -q .
sha256:9a35a475963c90d30369858cac746e156eff31f0542f7349297f9e976a9867d0
```

Without `reset=true` the repository's file got a veto, and used it on the Dockerfile itself. With it, only the release policy was consulted — and it is still a policy, not a waiver:

```console runnable
$ sed -i 's/alpine:3.22/busybox:1.37/' Dockerfile
$ docker build --policy reset=true,filename=.policy/release.rego -q .
ERROR: failed to build: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

The path restriction is a flat refusal rather than a security message, and it reads oddly the first time:

```console runnable
$ docker build --policy reset=true,filename=../outside/release.rego -q .
ERROR: failed to build: failed to stat policy file ../outside/release.rego: stat ../outside/release.rego: invalid argument
```

An absolute path gives the same `invalid argument`. `stat` is BuildKit stating a path inside the context, where `..` and `/` are not valid, so the message is about the context's filesystem and not about policy at all.

And the two ways a policy stops applying, both of which a repository can do to itself:

```console runnable
$ docker build --policy disabled=true -q .
sha256:1a4745e22431e4ecdca9819b2b75b55a34685e88b4de4b74c75a8135c7e0d18f
$ ls nopol
Dockerfile
$ docker build --policy strict=true -q nopol
sha256:5ddaf093c67675b0e7a83891b6cb70ea2dfbbd49844e5913671c4eef784842a0
```

`disabled=true` built the `busybox` Dockerfile the policy had just refused. `strict=true` built a context with no policy file in it at all, which is the point worth remembering: `strict` is about the builder being *able* to evaluate policies, not about there being one to evaluate. Neither flag is something a pipeline should let a repository supply.

Bake takes the same keys per target, as objects:

```hcl title="docker-bake.hcl"
target "release" {
  policy = [
    { filename = ".policy/release.rego", reset = true },
  ]
}
```

```quiz
id: ci-policy
question: "The release pipeline must apply `.policy/release.rego`, and a developer has committed a `Dockerfile.rego` that allows everything. Which build command still applies only the release policy?"
options:
  - "`docker buildx build --policy strict=true .`"
  - "`docker buildx build --policy filename=.policy/release.rego .`"
  - text: "`docker buildx build --policy reset=true,filename=.policy/release.rego .`"
    correct: true
  - "`docker buildx build --policy filename=/etc/release.rego .`"
explain: "Without `reset=true` both policies apply, which still refuses what the release policy refuses, but leaves the repository's file in the decision. `strict=true` only requires a builder that can evaluate policies, and a path outside the build context fails with `invalid argument`."
```

```command
id: policy-debug
question: "Build the current folder with plain progress output, logging every input's policy input and decision."
accept:
  - docker buildx build --progress=plain --policy log-level=debug .
  - docker buildx build --policy log-level=debug --progress=plain .
  - docker build --progress=plain --policy log-level=debug .
  - docker build --policy log-level=debug --progress=plain .
pattern: '^docker (buildx )?build(?=.* --progress(=| )plain( |$))(?=.* --policy(=| )log-level=debug( |$))( (--progress(=| )plain|--policy(=| )log-level=debug))+ \.$'
```

```mistakes
- **Forgetting `allow if input.local`.** Buildx cannot read the Dockerfile.
- **Comparing `repo`.** It changes form between Docker Hub and other registries; compare `fullRepo`.
- **`input.http.checksum != ""`.** Always true; compare the checksum with the value you expect.
- **Refusing the frontend.** A `# syntax` line is an image input too.
- **Tests with half an input.** Give each test every field the rules read.
- **Trusting the repository's policy for releases.** Apply the release policy with `reset=true` from the pipeline.
- **Expecting `strict=true` to require a policy.** It only requires a builder that supports them.
```

## Practice

```exercise
id: approved-bases
title: Approved bases, pinned
prompt: |
  The app in `~/lab/policy/app` builds on `alpine:3.22`, pinned by digest. `approved.json` beside it lists the repositories the team has approved:

  ```json
  {"images": ["docker.io/library/alpine", "docker.io/library/golang"]}
  ```

  Write its `Dockerfile.rego` so that it:

  - allows local inputs
  - allows an image only if its full repository is listed in `approved.json`, and only pinned by digest
  - refuses every other image with a message that names the image's reference

  The checks run `docker buildx policy eval` in the folder, and build the app.
file: /home/learner/lab/policy/app/Dockerfile.rego
lang: rego
starter: |
  package docker

  default allow := false

  allow if input.local

  decision := {"allow": allow}
lint:
  - name: The policy reads approved.json
    match: 'load_json\(\s*"approved\.json"\s*\)'
setup: |
  mkdir -p /home/learner/lab/policy/app && cd /home/learner/lab/policy/app
  [ -f approved.json ] || printf '{"images": ["docker.io/library/alpine", "docker.io/library/golang"]}\n' > approved.json
  d=""; n=0
  while [ -z "$d" ] && [ "$n" -lt 5 ]; do
    d=$(crane digest alpine:3.22 2>/dev/null) || d=""
    n=$((n + 1))
    if [ -z "$d" ]; then sleep 2; fi
  done
  case "$d" in
    sha256:*) printf 'FROM alpine:3.22@%s\nCMD ["echo", "approved"]\n' "$d" > Dockerfile ;;
    *) echo "alpine:3.22 did not resolve after 5 tries; is the registry reachable?" >&2; exit 1 ;;
  esac
before: |
  mkdir -p /home/learner/lab/policy/app && cd /home/learner/lab/policy/app
  [ -f approved.json ] || printf '{"images": ["docker.io/library/alpine", "docker.io/library/golang"]}\n' > approved.json
  d=""; n=0
  while [ -z "$d" ] && [ "$n" -lt 5 ]; do
    d=$(crane digest alpine:3.22 2>/dev/null) || d=""
    n=$((n + 1))
    if [ -z "$d" ]; then sleep 2; fi
  done
  case "$d" in
    sha256:*) printf 'FROM alpine:3.22@%s\nCMD ["echo", "approved"]\n' "$d" > Dockerfile ;;
    *) echo "alpine:3.22 did not resolve after 5 tries; is the registry reachable?" >&2; exit 1 ;;
  esac
checks:
  - name: alpine pinned by digest is allowed
    run: 'cd /home/learner/lab/policy/app && docker buildx policy eval "docker-image://alpine@$(crane digest alpine:3.22)" >/dev/null 2>&1 && echo allowed || echo refused'
    expect: allowed
  - name: alpine by tag alone is refused
    run: 'cd /home/learner/lab/policy/app && docker buildx policy eval docker-image://alpine:3.22 >/dev/null 2>&1 && echo allowed || echo refused'
    expect: refused
  - name: busybox is refused, by name
    run: 'cd /home/learner/lab/policy/app && out=$(docker buildx policy eval "docker-image://busybox@$(crane digest busybox:1.37)" 2>&1); case "$out" in *"policy denied: "*busybox*) echo "refused, naming busybox" ;; *) echo "$out" ;; esac'
    expect: refused, naming busybox
  - name: The list comes from approved.json
    run: 't=$(mktemp -d) && cp -r /home/learner/lab/policy/app/. "$t" && printf ''{"images": ["docker.io/library/busybox"]}\n'' > "$t/approved.json" && cd "$t" && { docker buildx policy eval "docker-image://busybox@$(crane digest busybox:1.37)" >/dev/null 2>&1 && echo "follows the file" || echo "ignores the file"; }; rm -rf "$t"'
    expect: follows the file
  - name: The app still builds
    run: 'cd /home/learner/lab/policy/app && docker build -q -t lab/app . >/dev/null 2>&1 && echo built || echo "build refused"'
    expect: built
solution: |
  package docker

  default allow := false

  approved := load_json("approved.json")

  allow if input.local

  allow if {
    input.image.fullRepo in approved.images
    input.image.isCanonical
  }

  deny_msg contains msg if {
    not allow
    input.image
    msg := sprintf("%s: use an approved image, pinned by digest", [input.image.ref])
  }

  decision := {"allow": allow, "deny_msg": deny_msg}
```

```exercise
id: pinned-download
title: One download, by content
prompt: |
  `~/lab/policy/fetch/Dockerfile` starts with `# syntax=docker/dockerfile:1`, builds on alpine pinned by digest, and downloads runc's checksum list:

  ```text
  https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum
  ```

  Its policy allows local inputs and pinned alpine, and the build fails. Extend the policy so that it also allows:

  - the Dockerfile frontend, `docker.io/docker/dockerfile`, and no other new image
  - that one download, and only with the content it has today: pin its SHA-256 in the policy

  The Dockerfile stays as it is, with no `--checksum`.
file: /home/learner/lab/policy/fetch/Dockerfile.rego
lang: rego
starter: |
  package docker

  default allow := false

  allow if input.local

  allow if {
    input.image.fullRepo == "docker.io/library/alpine"
    input.image.isCanonical
  }

  decision := {"allow": allow}
lint:
  - name: The policy compares the download's checksum
    match: 'input\.http\.checksum\s*=='
hints:
  - "`curl -fsSL URL | sha256sum` prints the file's SHA-256; the policy wants it as `sha256:…`."
  - "`input.http.url` names the file, and `input.http.checksum` its content."
setup: |
  mkdir -p /home/learner/lab/policy/fetch && cd /home/learner/lab/policy/fetch
  d=""; n=0
  while [ -z "$d" ] && [ "$n" -lt 5 ]; do
    d=$(crane digest alpine:3.22 2>/dev/null) || d=""
    n=$((n + 1))
    if [ -z "$d" ]; then sleep 2; fi
  done
  case "$d" in
    sha256:*) printf '# syntax=docker/dockerfile:1\nFROM alpine:3.22@%s\nADD https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum /runc.sha256sum\n' "$d" > Dockerfile ;;
    *) echo "alpine:3.22 did not resolve after 5 tries; is the registry reachable?" >&2; exit 1 ;;
  esac
before: |
  mkdir -p /home/learner/lab/policy/fetch && cd /home/learner/lab/policy/fetch
  d=""; n=0
  while [ -z "$d" ] && [ "$n" -lt 5 ]; do
    d=$(crane digest alpine:3.22 2>/dev/null) || d=""
    n=$((n + 1))
    if [ -z "$d" ]; then sleep 2; fi
  done
  case "$d" in
    sha256:*) printf '# syntax=docker/dockerfile:1\nFROM alpine:3.22@%s\nADD https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum /runc.sha256sum\n' "$d" > Dockerfile ;;
    *) echo "alpine:3.22 did not resolve after 5 tries; is the registry reachable?" >&2; exit 1 ;;
  esac
checks:
  - name: The build runs
    run: 'cd /home/learner/lab/policy/fetch && docker build -q -t lab/fetch . >/dev/null 2>&1 && echo built || echo "build refused"'
    expect: built
  - name: The frontend is allowed, and busybox is not
    run: 'cd /home/learner/lab/policy/fetch && docker buildx policy eval docker-image://docker/dockerfile:1 >/dev/null 2>&1 && ! docker buildx policy eval docker-image://busybox:1.37 >/dev/null 2>&1 && echo "frontend only" || echo "wrong images"'
    expect: frontend only
  - name: Another release's file is refused
    run: 'cd /home/learner/lab/policy/fetch && docker buildx policy eval https://github.com/opencontainers/runc/releases/download/v1.2.1/runc.sha256sum >/dev/null 2>&1 && echo allowed || echo refused'
    expect: refused
  - name: Other content at the same URL is refused
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/fetch/Dockerfile.rego "$t/" && printf ''package docker\n\ntest_other_content if {\n  not decision.allow with input as {"http": {"url": "https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum", "schema": "https", "host": "github.com", "path": "/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum", "checksum": "sha256:0000000000000000000000000000000000000000000000000000000000000000"}}\n}\n'' > "$t/Dockerfile_test.rego" && cd "$t" && { docker buildx policy test . >/dev/null 2>&1 && echo refused || echo "allowed other content"; }; rm -rf "$t"'
    expect: refused
solution: |
  package docker

  default allow := false

  allow if input.local

  # the frontend named by the Dockerfile's syntax line
  allow if input.image.fullRepo == "docker.io/docker/dockerfile"

  allow if {
    input.image.fullRepo == "docker.io/library/alpine"
    input.image.isCanonical
  }

  allow if {
    input.http.url == "https://github.com/opencontainers/runc/releases/download/v1.2.0/runc.sha256sum"
    input.http.checksum == "sha256:7afe82db69953c3844f76189a4e0f6b04fb70c11b58d7615d4637ca0054fe6fb"
  }

  decision := {"allow": allow}
```

```task
id: policy-tests
title: Tests that catch a broken policy
goal: |
  The button below writes `~/lab/policy/registry/Dockerfile.rego`, which allows only images from `localhost:5000/lab/`, pinned by digest.

  Next to it, write `Dockerfile_test.rego` with at least three tests that pass, and run them with `docker buildx policy test`. The checks then break copies of the policy, once by dropping the registry rule and once by dropping the digest rule, and your tests must fail on each.
setup: |
  mkdir -p /home/learner/lab/policy/registry && cd /home/learner/lab/policy/registry
  cat > Dockerfile.rego <<'EOF'
  package docker

  default allow := false

  allow if input.local

  # images from the team's registry, pinned by digest
  allow if {
    startswith(input.image.fullRepo, "localhost:5000/lab/")
    input.image.isCanonical
  }

  deny_msg contains msg if {
    not allow
    input.image
    msg := sprintf("%s: only localhost:5000/lab images, pinned by digest", [input.image.ref])
  }

  decision := {"allow": allow, "deny_msg": deny_msg}
  EOF
hints:
  - "One test allows a pinned `localhost:5000/lab/…` image, one refuses the same image by tag, one refuses a pinned image from another registry."
  - "An input for a pinned image needs `ref`, `fullRepo` and `isCanonical: true`; one by tag has no `isCanonical`."
checks:
  - name: Three or more tests pass
    run: 'cd /home/learner/lab/policy/registry && out=$(docker buildx policy test . 2>&1) && [ "$(printf ''%s\n'' "$out" | grep -c '': PASS'')" -ge 3 ] && echo passing || echo "not passing"'
    expect: passing
  - name: They fail when the registry rule is gone
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/registry/*.rego "$t/" && sed -i ''/startswith(input.image.fullRepo/d'' "$t/Dockerfile.rego" && cd "$t" && if ls ./*_test.rego >/dev/null 2>&1; then docker buildx policy test . >/dev/null 2>&1 && echo missed || echo caught; else echo "no tests"; fi; rm -rf "$t"'
    expect: caught
  - name: They fail when the digest rule is gone
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/registry/*.rego "$t/" && sed -i ''/input.image.isCanonical/d'' "$t/Dockerfile.rego" && cd "$t" && if ls ./*_test.rego >/dev/null 2>&1; then docker buildx policy test . >/dev/null 2>&1 && echo missed || echo caught; else echo "no tests"; fi; rm -rf "$t"'
    expect: caught
solution: |
  cd /home/learner/lab/policy/registry
  cat > Dockerfile_test.rego <<'EOF'
  package docker

  test_pinned_lab_image if {
    decision.allow with input as {"image": {"ref": "localhost:5000/lab/base@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8", "fullRepo": "localhost:5000/lab/base", "isCanonical": true}}
  }

  test_lab_image_by_tag if {
    not decision.allow with input as {"image": {"ref": "localhost:5000/lab/base:1", "fullRepo": "localhost:5000/lab/base", "tag": "1"}}
  }

  test_other_registry if {
    result := decision with input as {"image": {"ref": "docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8", "fullRepo": "docker.io/library/alpine", "isCanonical": true}}
    not result.allow
    count(result.deny_msg) == 1
  }
  EOF
  docker buildx policy test .
  cd /home/learner
```
