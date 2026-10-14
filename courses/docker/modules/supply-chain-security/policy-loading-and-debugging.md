---
id: policy-loading-and-debugging
title: "Build policies: loading, debugging and testing"
summary: "The lesson Build policies wrote a first Dockerfile.rego. This one runs everything around it on your node: which files a build loads and how --policy, Bake and a remote Git context change that, what a policy must return, the debug log from the caps request to the fields Buildx fetches and checks again, print() and docker buildx policy eval, what Rego may call and where load_json reads, docker buildx policy test and its surprising FAIL output, and two features the docs do not describe yet: a policy that checks every download a RUN step makes, and Buildx's own default policy."
minutes: 60
objectives:
  - Say which policy files a build loads, from `Dockerfile.rego` to `--policy`, Bake and a remote Git context, and change that with `reset`, `disabled`, `strict` and `cwd://`
  - Follow one evaluation in the debug log, from the caps request to fields Buildx fetches and checks again, and use `print()` and `docker buildx policy eval` to see inputs
  - Know what a policy must return, which Rego functions it may call, and where `load_json` reads from
  - Test a policy with `docker buildx policy test`, and read what its `PASS` and `FAIL` lines show
  - Check the downloads that `RUN` steps make with the `exec.proxy` capability
sources:
  - title: Using build policies
    url: https://docs.docker.com/build/policies/usage/
  - title: Debugging build policies
    url: https://docs.docker.com/build/policies/debugging/
  - title: Test build policies
    url: https://docs.docker.com/build/policies/testing/
  - title: "Build policies: built-in functions"
    url: https://docs.docker.com/build/policies/built-ins/
  - title: "docker buildx policy eval"
    url: https://docs.docker.com/reference/cli/docker/buildx/policy/eval/
  - title: "docker buildx policy test"
    url: https://docs.docker.com/reference/cli/docker/buildx/policy/test/
resources:
  - title: "Buildx v0.37.1: the policy package"
    url: https://github.com/docker/buildx/tree/v0.37.1/policy
    kind: reference
    note: "The source this lesson quotes: validate.go evaluates a policy, builtins.go lists the Rego functions it may call, funcs.go adds load_json and the signature helpers, default.rego is the built-in default policy, tester.go runs policy tests."
  - title: "Buildx v0.37.1: build/policy_loader.go"
    url: https://github.com/docker/buildx/blob/v0.37.1/build/policy_loader.go
    kind: reference
    note: "Where a policy file is read from: the build context, a remote context, or the current folder with cwd://."
  - title: "BuildKit v0.33.0: the exec proxy"
    url: https://github.com/moby/buildkit/blob/v0.33.0/util/network/proxyprovider/provider_linux.go
    kind: reference
    note: "The HTTP(S) proxy a RUN step goes through when a policy asks for exec.proxy, and the CA it adds to the step's trust store."
  - title: "Open Policy Agent: policy testing"
    url: https://www.openpolicyagent.org/docs/policy-testing
    kind: docs
    note: "The test framework that docker buildx policy test follows: test_ rules and with input as."
---

The lesson *Build policies* in this module wrote a first `Dockerfile.rego`, tested it and applied one from CI. This lesson covers what happens around the policy file. Everything below ran on the sandbox's node: Buildx v0.37.1 and BuildKit v0.33.0, the builder built into Docker Engine 29.8.1. Two lab servers run on the node for the downloads: `python3 -m http.server` on port 8000 serving `app.txt` (the text `hello`), and `git daemon` on port 9418 serving a repository `repo.git` with the tags `v1.0.0` and `v1.0.1`.

## Which policy a build loads

The folder for the first part has two Dockerfiles, each with a policy next to it, and a third policy that nothing loads by name:

```console runnable
$ ls
Dockerfile
Dockerfile.rego
app.Dockerfile
app.Dockerfile.rego
extra.rego
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo == "docker.io/library/alpine"

decision := {"allow": allow}
```

The `Dockerfile` is `FROM alpine:3.22` and `RUN echo hello > /hello`. Build it with `--progress=plain`, which prints every step's log, and keep only step `#1`, the step Buildx opens for the policy:

```console runnable
$ docker buildx build --progress=plain . 2>&1 | grep "^#1 "
#1 loading policies Dockerfile.rego
#1 ...
#1 loading policies Dockerfile.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.002 policy decision for source local://dockerfile: ALLOW
#1 0.011 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.013 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.020 checking policy for source local://context
#1 0.021 policy decision for source local://context: ALLOW
#1 0.028 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.031 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#1 DONE 0.2s
```

- **`loading policies Dockerfile.rego`** names the step. Buildx looked for a file named after the Dockerfile with `.rego` added, found `Dockerfile.rego` in the same folder, and loaded it. The line appears twice with `#1 ...` between them because the plain printer shows a step again each time it has new lines. If no policy is loaded, the step does not appear at all.
- **`checking policy for source …`** is one question Buildx asks the policy. A **source** is anything the build reads from outside: `local://dockerfile` is the Dockerfile itself, `local://context` the build context, `docker-image://…` an image.
- **`policy decision … : ALLOW`** is the answer. The number after `#1` is the time in seconds since the step started.
- **The image is checked twice.** The first check is the reference as the Dockerfile wrote it, `alpine:3.22`, before BuildKit resolved it. The second one is the same image by digest, `alpine:3.22@sha256:5291…`, once the tag was resolved. A rule has to allow both; the lesson *Build policies* shows why `isCanonical` is false in the first and true in the second.
- **`(linux/arm64)`** is the platform the image is checked for: the node is an arm64 machine.

With `-f`, the policy is named after that file:

```console runnable
$ cat app.Dockerfile app.Dockerfile.rego
FROM busybox:1.37
package docker

default allow := false

allow if input.local

deny_msg contains msg if {
	input.image
	msg := sprintf("%s is not allowed for the app image", [input.image.ref])
}

decision := {"allow": allow, "deny_msg": deny_msg}
$ docker buildx build --progress=plain -f app.Dockerfile . 2>&1 | grep -E "^#1 |ERROR"; echo "exit=${PIPESTATUS[0]}"
#1 loading policies app.Dockerfile.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.001 policy decision for source local://dockerfile: ALLOW
#1 0.005 checking policy for source docker-image://docker.io/library/busybox:1.37 (linux/arm64)
#1 0.007 policy decision for source docker-image://docker.io/library/busybox:1.37 (linux/arm64): DENY
#1 0.007  - docker.io/library/busybox:1.37 is not allowed for the app image
#1 ERROR: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
exit=1
```

`app.Dockerfile.rego` was loaded and `Dockerfile.rego` was not: each Dockerfile has its own policy, and a build loads only the one for the Dockerfile it builds. The DENY is followed by the policy's message, one line starting with `-` for each string in `deny_msg`. The error then says where the build stopped:

- `busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37` is the `FROM` line: BuildKit was about to look up the image, before pulling anything.
- `could not resolve image due to policy` is the reason.
- `source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY` names the source the policy refused.

`PIPESTATUS[0]` is the exit code of the build, the first command of the pipe: 1. `docker build` is the same command as `docker buildx build` in Engine 29 and loads policies the same way:

```console runnable
$ docker build --progress=plain -f app.Dockerfile . 2>&1 | grep -E "^#1 loading|ERROR"
#1 loading policies app.Dockerfile.rego
#1 ERROR: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

A Dockerfile in another folder gets the policy in its own folder, not in the context:

```console runnable
$ ls build
Dockerfile
Dockerfile.rego
$ docker buildx build --progress=plain -f build/Dockerfile . 2>&1 | grep -E "^#1 loading|DENY|ERROR"
#1 loading policies build/Dockerfile.rego
#1 0.008 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
0.008 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

`build/Dockerfile.rego` allows only local inputs, so the image was refused. The `ERROR` line appears once inside step `#1` and once as the build's own error; lines that do not start with `#1` are the summary Buildx prints at the end.

Two builds that load nothing: a folder whose Dockerfile has no policy next to it (a policy in a parent folder is not searched for), and a Dockerfile read from standard input with `-f -`:

```console runnable
$ ls sub; docker buildx build --progress=plain sub 2>&1 | grep -c "loading policies"
Dockerfile
0
$ docker buildx build --progress=plain -f - . < Dockerfile 2>&1 | grep -c "loading policies"
0
```

Both print 0: no `loading policies` line, so no policy ran.

`input.env.filename` tells a policy which Dockerfile it is checking, and it holds only the file's **base name**. A policy that prints it, loaded for `build/Dockerfile`:

```console runnable
$ docker buildx build --progress=plain -f build/Dockerfile . 2>&1 | grep -E "filename:"
#1 0.001 build/Dockerfile.rego:7: filename: Dockerfile local: dockerfile
#1 0.014 build/Dockerfile.rego:7: filename: Dockerfile local: context
```

The value is `Dockerfile`, as for the Dockerfile in the context's root: a rule on `input.env.filename` cannot tell the two apart. The line also shows the two local sources' names, `dockerfile` and `context`.

### A remote context brings its own policy

A build can take its context from a Git repository instead of a folder. A second repository on the lab's git daemon, `ctx.git`, holds a `Dockerfile`, an `app.txt`, a `Dockerfile.rego` and a `policy/strict.rego`:

```console runnable
$ git ls-remote git://localhost/ctx.git
aefb53fc5b0c723b4830a46bbc2e9bb49a750c21	HEAD
aefb53fc5b0c723b4830a46bbc2e9bb49a750c21	refs/heads/main
aefb53fc5b0c723b4830a46bbc2e9bb49a750c21	refs/tags/v2
$ docker buildx build --progress=plain git://localhost/ctx.git#v2 2>&1 | grep -E "^#[0-9]+ (loading|[0-9.]+ (checking|repository|policy decision))|^ERROR"
#2 loading policies Dockerfile.rego
#2 0.000 checking policy for source git://localhost/ctx.git#v2
#2 0.002 policy decision for source git://localhost/ctx.git#v2: ALLOW
#2 0.002 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#2 0.004 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#2 0.010 checking policy for source git://localhost/ctx.git#v2
#2 0.010 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#2 0.014 policy decision for source git://localhost/ctx.git#v2: ALLOW
#2 0.015 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
```

Buildx read `Dockerfile.rego` **from the repository**, at tag `v2`, and applied it. The step is `#2` here, because fetching the repository came first. The repository's policy decides for its own build, the same way a folder's does.

A `filename=` in `--policy` (next section) is also read from the repository:

```console runnable
$ docker buildx build --progress=plain --policy reset=true,filename=policy/strict.rego git://localhost/ctx.git#v2 2>&1 | grep -E "loading policies|DENY|^ERROR"
#2 loading policies policy/strict.rego
#2 0.004 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
#2 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
 > loading policies policy/strict.rego:
0.004 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

`policy/strict.rego` allows only Git and local sources, so it refused alpine. To judge a remote repository with a policy that you keep, and not with one inside the repository, point to a file on your machine with `cwd://` (below). `~/lab/dp/Dockerfile.rego` allows only local inputs and images:

```console runnable
$ docker buildx build --progress=plain --policy reset=true,filename=cwd://dp/Dockerfile.rego git://localhost/ctx.git#v2 2>&1 | grep -E "loading policies|DENY|^ERROR"
#1 loading policies cwd://dp/Dockerfile.rego
#1 0.003 policy decision for source git://localhost/ctx.git#v2: DENY
#1 ERROR: failed to solve: failed to read dockerfile: failed to load LLB: error evaluating the source policy: source "git://localhost/ctx.git#v2" not allowed by policy: action DENY
 > loading policies cwd://dp/Dockerfile.rego:
0.003 policy decision for source git://localhost/ctx.git#v2: DENY
ERROR: failed to build: failed to solve: failed to read dockerfile: failed to load LLB: error evaluating the source policy: source "git://localhost/ctx.git#v2" not allowed by policy: action DENY
```

The context itself, `git://localhost/ctx.git#v2`, is a source like any other, and this policy refused it before Buildx could read the Dockerfile.

## Adding and replacing policies with `--policy`

`--policy` takes comma-separated keys. The build command's help lists them:

```console runnable
$ docker buildx build --help | grep -i -A1 policy
      --policy stringArray            Policy configuration (format:
                                      "filename=path[,filename=path][,reset=true|false][,disabled=true|false][,strict=true|false][,log-level=level]")
```

| Key | What it does |
| --- | --- |
| `filename=PATH` | Loads one more policy file. |
| `reset=true` | Drops the automatic `<Dockerfile>.rego`, so only the `filename=` files are loaded. |
| `disabled=true` | Loads no policy at all. |
| `strict=true` | Fails the build if the builder cannot evaluate policies. |
| `log-level=LEVEL` | Sets how much the policy step logs. |

Add `extra.rego`, which allows only images pinned by digest:

```console runnable
$ cat extra.rego
package docker

default allow := false

allow if input.local
allow if input.image.isCanonical

deny_msg contains msg if {
	input.image
	not input.image.isCanonical
	msg := sprintf("%s is not pinned by digest", [input.image.ref])
}

decision := {"allow": allow, "deny_msg": deny_msg}
$ docker buildx build --progress=plain --policy filename=extra.rego . 2>&1 | grep -E "^#1 |ERROR"
#1 loading policies Dockerfile.rego, extra.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.001 policy decision for source local://dockerfile: ALLOW
#1 0.001 checking policy for source local://dockerfile
#1 0.002 policy decision for source local://dockerfile: ALLOW
#1 0.006 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.008 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.008 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.011 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
#1 0.011  - docker.io/library/alpine:3.22 is not pinned by digest
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

- **`loading policies Dockerfile.rego, extra.rego`**: both files, the automatic one first.
- **Each source is checked once per policy**: `local://dockerfile` twice, the image twice.
- **Every policy has to allow a source.** `Dockerfile.rego` allowed `alpine:3.22` and `extra.rego` refused it, so the build stopped.

`reset=true` leaves the automatic file out, and each `--policy` adds its files:

```console runnable
$ docker buildx build --progress=plain --policy reset=true,filename=extra.rego . 2>&1 | grep -E "^#1 loading|ERROR"
#1 loading policies extra.rego
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ docker buildx build --progress=plain --policy filename=extra.rego --policy filename=app.Dockerfile.rego . 2>&1 | grep -E "^#1 loading|ERROR"
#1 loading policies Dockerfile.rego, extra.rego, app.Dockerfile.rego
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ docker buildx build --progress=plain --policy reset=true,filename=policies/pinned.rego . 2>&1 | grep -E "^#1 loading|ERROR"
#1 loading policies policies/pinned.rego
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

A path is relative to the **build context**, `.` here, and must stay inside it:

```console runnable
$ docker buildx build --policy filename=missing.rego . 2>&1 | tail -n 1
ERROR: failed to build: policy file missing.rego not found
$ docker buildx build --policy filename=../extra.rego . 2>&1 | tail -n 1
ERROR: failed to build: failed to stat policy file ../extra.rego: stat ../extra.rego: invalid argument
$ docker buildx build --policy filename=/home/learner/lab/pol/extra.rego . 2>&1 | tail -n 1
ERROR: failed to build: failed to stat policy file /home/learner/lab/pol/extra.rego: stat /home/learner/lab/pol/extra.rego: invalid argument
$ docker buildx build --policy filename=extra . 2>&1 | tail -n 1
ERROR: failed to build: policy file extra not found
```

`invalid argument` is what Go's `os.Root` returns for a path that leaves its folder. The last command shows that `.rego` is not added for you. The absolute path failed because the context was given as `.`; Buildx turns an absolute path into one relative to the context only when the context is absolute too (`normalizeLocalPolicyPath`, from the source):

```console runnable
$ docker buildx build --progress=plain --policy reset=true,filename=/home/learner/lab/cw/app/release.rego /home/learner/lab/cw/app 2>&1 | grep -E "loading policies|^ERROR"
#1 loading policies /home/learner/lab/cw/app/release.rego
 > loading policies /home/learner/lab/cw/app/release.rego:
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

### `cwd://`: a policy from outside the context

The docs do not mention this prefix; it is in `build/policy_loader.go` (from the source). `filename=cwd://PATH` reads the file relative to the folder you run the command from, not the context. It is the way to apply a CI policy kept next to, not inside, the application:

```console runnable
$ find . -type f | sort
./app/Dockerfile
./ci/release.rego
$ docker buildx build --progress=plain --policy filename=ci/release.rego app 2>&1 | tail -n 1
ERROR: failed to build: policy file ci/release.rego not found
$ docker buildx build --progress=plain --policy filename=cwd://ci/release.rego app 2>&1 | grep -E "loading policies|^ERROR"
#1 loading policies cwd://ci/release.rego
 > loading policies cwd://ci/release.rego:
ERROR: failed to build: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ cd app && docker buildx build --progress=plain --policy filename=cwd://../ci/release.rego . 2>&1 | tail -n 1
ERROR: failed to build: failed to stat policy file cwd://../ci/release.rego: stat ../ci/release.rego: invalid argument
```

Without the prefix, `ci/release.rego` was looked for in `app`, the context. With it, the file was read from the current folder and the build ran under it, refusing the unpinned alpine. `cwd://` cannot climb out of the current folder either: `../` is refused the same way.

### One policy with two files, or two policies

A policy can be split over several files of the same package. `approved.rego` holds only a list, `main.rego` the rules that use it:

```console runnable
$ cat m/approved.rego m/main.rego
package docker

approved_repos := {
	"docker.io/library/alpine",
	"docker.io/library/busybox",
}
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo in approved_repos
allow if input.http.host == "localhost:8000"

decision := {"allow": allow}
$ docker buildx build --progress=plain --policy reset=true,filename=main.rego,filename=approved.rego m 2>&1 | grep -E "loading policies|DENY|ERROR"
#1 loading policies main.rego, approved.rego
$ docker buildx build --progress=plain --policy reset=true,filename=main.rego m 2>&1 | grep -E "ERROR" | head -n 2
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: main.rego:6: rego_unsafe_var_error: var approved_repos is unsafe
$ docker buildx build --progress=plain --policy reset=true,filename=main.rego --policy filename=approved.rego m 2>&1 | grep -E "ERROR" | head -n 2
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: main.rego:6: rego_unsafe_var_error: var approved_repos is unsafe
```

- **Two `filename=` in one `--policy`** make **one** policy of two files, compiled together, so `main.rego` sees `approved_repos`. The build had nothing to refuse.
- **`main.rego` alone** fails to compile: `var approved_repos is unsafe` is Rego's way of saying the name is not defined anywhere.
- **Two `--policy` flags** make **two** policies, each compiled on its own, and `main.rego` fails the same way.

### `reset`, `disabled` and `strict`

```console runnable
$ docker buildx build --progress=plain --policy reset=true . 2>&1 | grep -c "loading policies"
0
$ docker buildx build --progress=plain --policy disabled=true -f app.Dockerfile . 2>&1 | grep -cE "loading policies|ERROR"
0
$ docker buildx build --progress=plain --policy disabled=true,filename=extra.rego . 2>&1 | grep -E "loading policies|ERROR"
ERROR: failed to build: disabled policy cannot be combined with other policy flags
$ docker buildx build --progress=plain --policy disabled=true --policy filename=extra.rego . 2>&1 | grep -E "loading policies|ERROR"
ERROR: failed to build: disabled policy cannot be combined with other policy flags
```

- **`reset=true` with no file** loads nothing, the same as `disabled=true`.
- **`disabled=true`** built `app.Dockerfile`, whose policy refuses busybox: no loading line, no error. It cannot be combined with any other key, in one flag or in two.

`strict=true` in the folder `sub`, which has no policy:

```console runnable
$ docker buildx build --progress=plain --policy strict=true sub 2>&1 | grep -cE "loading policies|ERROR"; echo "exit=${PIPESTATUS[0]}"
0
exit=0
```

The build succeeded with no policy at all. The docs say strict mode "fails the build if no policy loads or if the BuildKit daemon doesn't support policies" (from the docs); only the second half is true. Buildx checks strict mode once per loaded policy, and fails with `strict policy is not supported by the current BuildKit daemon, please upgrade to version v0.27+` (from the source, `build/opt.go`) when the builder is too old. With no policy loaded there is nothing to check. To make sure a policy is applied, name it with `filename=`: a missing file fails the build, as `missing.rego` did above.

Values are checked before anything runs:

```console runnable
$ docker buildx build --policy strict . 2>&1 | tail -n 1
ERROR: invalid value strict
$ docker buildx build --policy disabled=yes . 2>&1 | tail -n 1
ERROR: invalid value disabled=yes: strconv.ParseBool: parsing "yes": invalid syntax
$ docker buildx build --policy mode=strict . 2>&1 | tail -n 1
ERROR: invalid value mode=strict
$ docker buildx build --policy extra.rego . 2>&1 | tail -n 1
ERROR: invalid value extra.rego
```

Every key needs `=`, booleans are what Go's `strconv.ParseBool` accepts (`true`, `false`, `1`, `0`, `t`, `f`), and a bare file name is not a shortcut for `filename=`.

## How much the policy step logs

`log-level` takes `none`, `error`, `warn`, `info` (the default) or `debug`. Count the timed lines of step `#1` for the busybox build at each level:

```console runnable
$ docker buildx build --progress=plain --policy log-level=none -f app.Dockerfile . 2>&1 | grep -cE '^#1 [0-9]'
0
$ docker buildx build --progress=plain --policy log-level=error -f app.Dockerfile . 2>&1 | grep -cE '^#1 [0-9]'
0
$ docker buildx build --progress=plain --policy log-level=warn -f app.Dockerfile . 2>&1 | grep -cE '^#1 [0-9]'
0
$ docker buildx build --progress=plain --policy log-level=info -f app.Dockerfile . 2>&1 | grep -cE '^#1 [0-9]'
5
$ docker buildx build --progress=plain --policy log-level=debug -f app.Dockerfile . 2>&1 | grep -cE '^#1 [0-9]'
40
```

Below `info` the step shows nothing at all, not even the denial or the policy's message. The step does not even open, so `#1` becomes the next step:

```console runnable
$ docker buildx build --progress=plain --policy log-level=warn -f app.Dockerfile . 2>&1 | grep -E "^#1 |ERROR"
#1 [internal] load build definition from app.Dockerfile
#1 transferring dockerfile: 59B done
#1 DONE 0.0s
ERROR: failed to build: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

The build still fails: the level changes what is printed, never the decision. It is a logrus level, so `trace` is accepted too and prints the same as `debug`; when `log-level` is given twice, the last one wins:

```console runnable
$ docker buildx build --progress=plain --policy log-level=trace -f app.Dockerfile . 2>&1 | grep -cE "policy input"
3
$ docker buildx build --progress=plain --policy log-level=info --policy log-level=none -f app.Dockerfile . 2>&1 | grep -cE "^#1 [0-9]"
0
```

## Policies in Bake

Bake finds `<Dockerfile>.rego` the same way, and a target's `policy` attribute adds files. The docs show the attribute as a list of file names (from the docs):

```console runnable
$ cat docker-bake.hcl; docker buildx bake --progress=plain 2>&1 | grep -E "^#1 loading|ERROR"
target "default" {
  dockerfile = "Dockerfile"
  policy = ["extra.rego"]
}
ERROR: docker-bake.hcl:3,12-13: Unsuitable value type; Unsuitable value: invalid value extra.rego
```

Bake parses each string as the value of a `--policy` flag, so a bare file name is refused the way `--policy extra.rego` was. Write the key:

```console runnable
$ cat docker-bake.hcl; docker buildx bake --progress=plain 2>&1 | grep -E "^#1 loading|ERROR"
target "default" {
  dockerfile = "Dockerfile"
  policy = ["filename=extra.rego"]
}
#3 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

`extra.rego` refused the unpinned alpine, so it was loaded. The step number differs in Bake (`#3`), so match on `loading policies` there. Objects hold the same keys, including `reset` and `disabled`, which the docs say Bake files cannot set (from the docs):

```console runnable
$ cat docker-bake.hcl
target "default" {
  dockerfile = "Dockerfile"
  policy = [
    { filename = "extra.rego" },
  ]
}

target "app" {
  dockerfile = "app.Dockerfile"
}

target "release" {
  dockerfile = "Dockerfile"
  policy = [
    { filename = "policies/pinned.rego", reset = true },
  ]
}

target "nopolicy" {
  dockerfile = "app.Dockerfile"
  policy = [
    { disabled = true },
  ]
}

target "loud" {
  dockerfile = "app.Dockerfile"
  policy = [
    { reset = true, filename = "app.Dockerfile.rego", log-level = "debug" },
  ]
}
$ docker buildx bake --print default release nopolicy 2>&1 | grep -A6 "\"policy\""
      "policy": [
        {
          "Files": [
            {
              "Filename": "extra.rego",
              "Data": null
            }
--
      "policy": [
        {
          "Files": null,
          "Reset": false,
          "Disabled": true,
          "Strict": null,
          "LogLevel": null
--
      "policy": [
        {
          "Files": [
            {
              "Filename": "policies/pinned.rego",
              "Data": null
            }
$ docker buildx bake --progress=plain default 2>&1 | grep -E "loading policies|DENY|^ERROR"
#3 loading policies Dockerfile.rego, extra.rego
#3 0.011 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
#3 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
 > loading policies Dockerfile.rego, extra.rego:
0.011 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): DENY
ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ docker buildx bake --progress=plain release 2>&1 | grep -E "loading policies|^ERROR"
#3 loading policies policies/pinned.rego
 > loading policies policies/pinned.rego:
ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ docker buildx bake --progress=plain nopolicy 2>&1 | grep -E "loading policies|ERROR"; echo "exit=${PIPESTATUS[0]}"
exit=0
$ docker buildx bake --progress=plain loud 2>&1 | grep -E "loading policies|policy input|unknowns|policy response|^ERROR"
#3 loading policies app.Dockerfile.rego
#3 0.000 policy input: {
#3 0.005 policy input: {
#3 0.006 policy response: &{Allow:0x4f7ea870b95a DenyMessages:[] Caps:map[]}
#3 0.011 policy input: {
#3 0.011 unknowns for policy evaluation: [image.checksum image.labels image.user image.volumes image.workingDir image.env image.hasProvenance image.provenance image.signatures]
#3 0.013 policy response: &{Allow:0x4f7ea8663168 DenyMessages:[docker.io/library/busybox:1.37 is not allowed for the app image] Caps:map[]}
 > loading policies app.Dockerfile.rego:
0.011 unknowns for policy evaluation: [image.checksum image.labels image.user image.volumes image.workingDir image.env image.hasProvenance image.provenance image.signatures]
0.013 policy response: &{Allow:0x4f7ea8663168 DenyMessages:[docker.io/library/busybox:1.37 is not allowed for the app image] Caps:map[]}
ERROR: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

- **`--print`** shows the resolved targets as JSON. Each policy entry has `Files` (a `Data` field is filled only for built-in policies), `Reset`, `Disabled`, `Strict` and `LogLevel`, `null` when not set.
- **`release`** loaded only `policies/pinned.rego`: `reset = true` dropped `Dockerfile.rego`.
- **`nopolicy`** built `app.Dockerfile` with no policy: `disabled = true` works in the file.
- **`loud`** logged the policy input for its own policy only: `log-level` is per entry.

`--set` sets the attribute from the command line, with the flag's syntax:

```console runnable
$ docker buildx bake --progress=plain --set app.policy=filename=extra.rego app 2>&1 | grep -E "loading policies|^ERROR"
#3 loading policies app.Dockerfile.rego, extra.rego
 > loading policies app.Dockerfile.rego, extra.rego:
ERROR: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
$ docker buildx bake --progress=plain --set app.policy=reset=true,filename=extra.rego app 2>&1 | grep -E "loading policies|^ERROR"
#3 loading policies extra.rego
 > loading policies extra.rego:
ERROR: failed to solve: busybox:1.37: failed to resolve source metadata for docker.io/library/busybox:1.37: could not resolve image due to policy: source "docker-image://docker.io/library/busybox:1.37" not allowed by policy: action DENY
```

Bake's own `--policy` flag is narrower. It applies to every target, so it takes no files and no `reset`:

```console runnable
$ docker buildx bake --help | grep -A1 -- "--policy"
      --policy stringArray     Global policy evaluation options (format:
                               "[disabled=true|false][,strict=true|false][,log-level=level]")
$ docker buildx bake --progress=plain --policy reset=true,filename=policies/pinned.rego app 2>&1 | grep -E "^#1 loading|ERROR"
ERROR: --policy does not accept filename; define policy files in the bake definition
$ docker buildx bake --policy reset=true app 2>&1 | tail -n 1
ERROR: --policy does not accept reset; define policy composition in the bake definition
$ docker buildx bake --progress=plain --policy disabled=true app 2>&1 | grep -E "loading policies|ERROR"; echo "exit=${PIPESTATUS[0]}"
exit=0
$ docker buildx bake --progress=plain --policy strict=true,log-level=none app 2>&1 | grep -E "^#1 |ERROR"
ERROR: invalid value log-level=none: not a valid logrus Level: "none"
```

`bake --policy disabled=true` switches off every target's policies. `log-level=none`, accepted by `docker buildx build`, is refused by Bake's parser as `not a valid logrus Level`; use `error` there.

## What a policy must return

Buildx reads one value from the policy: `data.docker.decision`, an object with up to three keys:

| Key | Type | Meaning |
| --- | --- | --- |
| `allow` | boolean | The decision. Missing means not allowed. |
| `deny_msg` | list of strings | Messages printed under the decision, one line each. |
| `caps` | object | Capabilities the build should turn on; `exec.proxy` is the only one (see below). |

Five broken policies, each built in the folder `broken`:

```console runnable
$ cat broken/Dockerfile.rego; docker buildx build --progress=plain broken 2>&1 | grep -E "^#1 |ERROR"
package build

default allow := false

allow if input.local

decision := {"allow": allow}
ERROR: failed to build: failed to evaluate policy caps: policy returned zero result
$ cat broken/Dockerfile.rego; docker buildx build --progress=plain broken 2>&1 | grep -E "^#1 |ERROR"
package docker

default allow := false

allow if input.local
ERROR: failed to build: failed to evaluate policy caps: policy returned zero result
$ cat broken/Dockerfile.rego; docker buildx build --progress=plain broken 2>&1 | grep -E "^#1 |ERROR"
package docker

allow if input.local
allow if input.image

decision := {"allow": allow}
ERROR: failed to build: failed to evaluate policy caps: policy returned zero result
$ cat broken/Dockerfile.rego; docker buildx build --progress=plain broken 2>&1 | grep -E "^#1 |ERROR"
package docker

decision := {"allow": true, "deny_msg": ["unused"]}
#1 loading policies broken/Dockerfile.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.003 policy decision for source local://dockerfile: ALLOW
#1 0.003  - unused
#1 0.010 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.013 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.013  - unused
#1 0.020 checking policy for source local://context
#1 0.021 policy decision for source local://context: ALLOW
#1 0.021  - unused
#1 0.028 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.030 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#1 0.030  - unused
#1 DONE 0.1s
$ cat broken/Dockerfile.rego; docker buildx build --progress=plain broken 2>&1 | grep -E "^#1 |ERROR"
package docker

decision := {"allow": "yes"}
ERROR: failed to build: failed to evaluate policy caps: invalid allowed property type string, expecting bool
```

1. **`package build`**: Buildx asks for `data.docker.decision`, which does not exist. `policy returned zero result` means the query had no answer.
2. **No `decision` rule**: the same error. `allow` alone is not read.
3. **No `default allow`**: `decision` is defined only when `allow` is, and the very first evaluation, the **caps request** described below, has no source at all, so neither rule matches. The build fails before checking anything. `default allow := false` makes `decision` always defined.
4. **`deny_msg` with `allow: true`**: the messages are printed under every ALLOW. They are not only for denials.
5. **`"allow": "yes"`**: the type is checked: `invalid allowed property type string, expecting bool`.

The error prefix `failed to evaluate policy caps` appears in every one of them because the caps request is the first time Buildx runs the policy. A parse error shows the file, line and a caret:

```console runnable
$ cat broken/Dockerfile.rego; docker buildx build broken 2>&1 | grep -A8 ERROR
package docker

allow if {
	input.local
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: broken/Dockerfile.rego:5: rego_parse_error: unexpected eof token
	input.local
	          ^
$ cat r3/Dockerfile.rego; docker buildx build r3 2>&1 | grep -A3 ERROR
package docker

default allow := false

allow { input.local }

decision := {"allow": allow}
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: r3/Dockerfile.rego:5: rego_parse_error: `if` keyword is required before rule body
```

The second one is valid in older Rego: `allow { input.local }`. Build policies are parsed as Rego v1, which requires `if` before a rule body and `contains` for sets, so examples written for OPA before 1.0 must be updated.

## Following one evaluation in the debug log

This Dockerfile reads from all four kinds of source: an image, a download and a Git repository, plus the local context. The policy allows the download only with a known SHA-256, and the Git source only at tag `v1.0.1`:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM alpine:3.22
ADD http://localhost:8000/app.txt /app.txt
ADD git://localhost/repo.git#v1.0.1 /src
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo == "docker.io/library/alpine"
allow if input.http.checksum == "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
allow if input.git.tagName == "v1.0.1"

decision := {"allow": allow}
```

Build it with `--policy log-level=debug`. The output is 150 lines; here it is in order, in four parts. First, before any source:

```console runnable
$ docker buildx build --progress=plain --policy log-level=debug . 2>&1 | grep "^#1 "
#1 loading policies Dockerfile.rego
#1 ...
#1 loading policies Dockerfile.rego
#1 0.000 policy input: {
#1 0.000   "env": {
#1 0.000     "filename": "Dockerfile",
#1 0.000     "capsRequest": true,
#1 0.000     "depth": 0
#1 0.000   }
#1 0.000 }
```

This is the **caps request**: Buildx runs the policy once with only `input.env` and `capsRequest: true`, to read `decision.caps` before the build starts. The docs do not describe it (from the source: `CheckCaps` in `validate.go`). `depth` is 0 for a source the build reads directly; it counts levels when a policy checks the materials listed in an image's provenance.

Next come the Dockerfile, the image by tag and the context:

```text
#1 0.004 checking policy for source local://dockerfile
#1 0.004 policy input: {
#1 0.004   "env": {
#1 0.004     "filename": "Dockerfile",
#1 0.004     "depth": 0
#1 0.004   },
#1 0.004   "local": {
#1 0.004     "name": "dockerfile"
#1 0.004   }
#1 0.004 }
#1 0.006 policy response: &{Allow:0x1c11ed5c036a DenyMessages:[] Caps:map[]}
#1 0.006 policy decision for source local://dockerfile: ALLOW
#1 0.016 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.016 policy input: {
#1 0.016   "env": {
#1 0.016     "filename": "Dockerfile",
#1 0.016     "depth": 0
#1 0.016   },
#1 0.016   "image": {
#1 0.016     "ref": "docker.io/library/alpine:3.22",
#1 0.016     "host": "docker.io",
#1 0.016     "repo": "alpine",
#1 0.016     "fullRepo": "docker.io/library/alpine",
#1 0.016     "tag": "3.22",
#1 0.016     "platform": "linux/arm64",
#1 0.016     "os": "linux",
#1 0.016     "arch": "arm64"
#1 0.016   }
#1 0.016 }
#1 0.016 unknowns for policy evaluation: [image.checksum image.labels image.user image.volumes image.workingDir image.env image.hasProvenance image.provenance image.signatures]
#1 0.018 policy response: &{Allow:0x1c11ed578c50 DenyMessages:[] Caps:map[]}
#1 0.018 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.026 checking policy for source local://context
#1 0.026 policy input: {
#1 0.026   "env": {
#1 0.026     "filename": "Dockerfile",
#1 0.026     "depth": 0
#1 0.026   },
#1 0.026   "local": {
#1 0.026     "name": "context"
#1 0.026   }
#1 0.026 }
#1 0.028 policy response: &{Allow:0x1c11ed83e1d8 DenyMessages:[] Caps:map[]}
#1 0.028 policy decision for source local://context: ALLOW
```

- **`policy input`** is the whole `input` document the policy saw, as JSON.
- **`unknowns for policy evaluation`** lists the fields this source could have but that Buildx has not fetched: for an image, everything that needs its manifest, config or attestations.
- **`policy response`** is Buildx's Go struct printed as is. `Allow:0x…` is a memory address, a pointer to the boolean, not the value; the decision line under it gives the value.
- **`input.local.name`** tells the two local sources apart: `dockerfile`, then `context`.

The policy compared only `fullRepo`, so the image was decided without fetching anything. Then three sources are checked at once, and their lines interleave:

```text
#1 0.036 checking policy for source http://localhost:8000/app.txt
#1 0.036 policy input: {
#1 0.036   "env": {
#1 0.036     "filename": "Dockerfile",
#1 0.036     "depth": 0
#1 0.036   },
#1 0.036   "http": {
#1 0.036     "url": "http://localhost:8000/app.txt",
#1 0.036     "schema": "http",
#1 0.036     "host": "localhost:8000",
#1 0.036     "path": "/app.txt"
#1 0.036   }
#1 0.036 }
#1 0.036 unknowns for policy evaluation: [http.checksum]
#1 0.036 checking policy for source git://localhost/repo.git#v1.0.1
#1 0.036 policy input: {
#1 0.036   "env": {
#1 0.036     "filename": "Dockerfile",
#1 0.036     "depth": 0
#1 0.036   },
#1 0.036   "git": {
#1 0.036     "schema": "git",
#1 0.036     "host": "localhost",
#1 0.036     "remote": "git://localhost/repo.git",
#1 0.036     "fullURL": "git://localhost/repo.git"
#1 0.036   }
#1 0.036 }
#1 0.036 unknowns for policy evaluation: [git.tagName git.branch git.ref git.checksum git.isAnnotatedTag git.commitChecksum git.isSHA256 git.tag git.commit]
#1 0.036 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.036 policy input: {
#1 0.036   "env": {
#1 0.036     "filename": "Dockerfile",
#1 0.036     "depth": 0
#1 0.036   },
#1 0.036   "image": {
#1 0.036     "ref": "docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
#1 0.036     "host": "docker.io",
#1 0.036     "repo": "alpine",
#1 0.036     "fullRepo": "docker.io/library/alpine",
#1 0.036     "tag": "3.22",
#1 0.036     "platform": "linux/arm64",
#1 0.036     "os": "linux",
#1 0.036     "arch": "arm64",
#1 0.036     "isCanonical": true,
#1 0.036     "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
#1 0.036   }
#1 0.036 }
#1 0.036 unknowns for policy evaluation: [image.labels image.user image.volumes image.workingDir image.env image.hasProvenance image.provenance image.signatures]
#1 0.038 collected unknowns: [http.checksum]
#1 0.038 policy decision for source http://localhost:8000/app.txt: resolve missing fields [http.checksum]
#1 0.039 collected unknowns: [git.tagName]
#1 0.039 policy decision for source git://localhost/repo.git#v1.0.1: resolve missing fields [git.tagName]
#1 0.040 policy response: &{Allow:0x1c11ed8afae0 DenyMessages:[] Caps:map[]}
#1 0.040 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
```

- **The image by digest** has `isCanonical: true` and a `checksum` taken from the reference itself, so nothing was fetched for it and `checksum` is no longer in its unknowns. It was allowed at 0.040.
- **The download's rule reads `input.http.checksum`** and the Git rule reads `input.git.tagName`, and neither is known yet. Buildx evaluates the policy with those fields marked unknown and records the ones a rule actually needed: `collected unknowns`.
- **`resolve missing fields`** is the decision for those two: neither ALLOW nor DENY. BuildKit is asked to fetch the fields; for `http.checksum` that means downloading the file, for `git.tagName` contacting the Git server.

The same sources are then checked again with the fields filled in. The printer's `#1 ...` and repeated `loading policies` lines are left out of this excerpt:

```text
#1 0.046 checking policy for source http://localhost:8000/app.txt
#1 0.046 policy input: {
#1 0.046   "env": {
#1 0.046     "filename": "Dockerfile",
#1 0.046     "depth": 0
#1 0.046   },
#1 0.046   "http": {
#1 0.046     "url": "http://localhost:8000/app.txt",
#1 0.046     "schema": "http",
#1 0.046     "host": "localhost:8000",
#1 0.046     "path": "/app.txt",
#1 0.046     "checksum": "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
#1 0.046   }
#1 0.046 }
#1 0.047 policy response: &{Allow:0x1c11ed6b3ab8 DenyMessages:[] Caps:map[]}
#1 0.047 policy decision for source http://localhost:8000/app.txt: ALLOW
#1 0.128 checking policy for source git://localhost/repo.git#v1.0.1
#1 0.128 policy input: {
#1 0.128   "env": {
#1 0.128     "filename": "Dockerfile",
#1 0.128     "depth": 0
#1 0.128   },
#1 0.128   "git": {
#1 0.128     "schema": "git",
#1 0.128     "host": "localhost",
#1 0.128     "remote": "git://localhost/repo.git",
#1 0.128     "fullURL": "git://localhost/repo.git",
#1 0.128     "tagName": "v1.0.1",
#1 0.128     "ref": "refs/tags/v1.0.1",
#1 0.128     "checksum": "4c567e0b79849f232d7fe253ac7cc840457914ef",
#1 0.128     "commitChecksum": "fc8a870c092e44346d1e5e217af46c5d43aa92a2",
#1 0.128     "isAnnotatedTag": true
#1 0.128   }
#1 0.128 }
#1 0.128 unknowns for policy evaluation: [git.commit git.tag]
#1 0.130 policy response: &{Allow:0x1c11ed5c1800 DenyMessages:[] Caps:map[]}
#1 0.130 policy decision for source git://localhost/repo.git#v1.0.1: ALLOW
```

- **The download** now has `checksum`, and it matches the policy's value.
- **The Git source** got more than was asked for: one request to the server returns the tag name, the full ref, `checksum` (for an annotated tag, the SHA-1 of the tag object), `commitChecksum` (the commit it points to) and `isAnnotatedTag`. Only `commit` and `tag`, the parsed objects, would need another fetch. The next lesson covers these fields.

That run of checks and re-checks is why the docs' *Debugging* page says the same source can appear more than once (from the docs).

### `input.env` and `input.local`

`input.env` describes the build, not the source. Build a two-stage Dockerfile with a target, build arguments and a label:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS base
ARG MODE=dev
FROM base AS release
$ docker buildx build --progress=plain --policy log-level=debug --target release --build-arg MODE=prod --build-arg EMPTY= --label team=lab . 2>&1 | sed -n "/checking policy for source docker-image/,/^#1 [0-9.]* }/p" | head -n 30
#1 0.011 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.011 policy input: {
#1 0.011   "env": {
#1 0.011     "args": {
#1 0.011       "EMPTY": "",
#1 0.011       "MODE": "prod"
#1 0.011     },
#1 0.011     "labels": {
#1 0.011       "team": "lab"
#1 0.011     },
#1 0.011     "filename": "Dockerfile",
#1 0.011     "target": "release",
#1 0.011     "depth": 0
#1 0.011   },
#1 0.011   "image": {
#1 0.011     "ref": "docker.io/library/alpine:3.22",
#1 0.011     "host": "docker.io",
#1 0.011     "repo": "alpine",
#1 0.011     "fullRepo": "docker.io/library/alpine",
#1 0.011     "tag": "3.22",
#1 0.011     "platform": "linux/arm64",
#1 0.011     "os": "linux",
#1 0.011     "arch": "arm64"
#1 0.011   }
#1 0.011 }
#1 0.026 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.026 policy input: {
#1 0.026   "env": {
#1 0.026     "args": {
#1 0.026       "EMPTY": "",
```

| Field | Comes from |
| --- | --- |
| `args` | `--build-arg`: every one given, even an empty `EMPTY=`, and none of the Dockerfile's `ARG` defaults (`MODE=dev` does not appear). |
| `labels` | `--label` |
| `filename` | The Dockerfile's base name. |
| `target` | `--target`; the field is absent without it, as in the build above. |
| `capsRequest` | `true` only in the caps request. |
| `depth` | 0, or the level of a provenance material. |

A `--build-arg NAME` without a value takes the value from the environment, and is left out when the variable is not set:

```console runnable
$ FROMENV=yes docker buildx build --progress=plain --policy log-level=debug -f build/Dockerfile --build-arg FROMENV --build-arg NOVAL . 2>&1 | grep -m1 -A7 "\"args\""
#1 0.000     "args": {
#1 0.000       "FROMENV": "yes"
#1 0.000     },
#1 0.000     "filename": "Dockerfile",
#1 0.000     "capsRequest": true,
#1 0.000     "depth": 0
#1 0.000   }
#1 0.000 }
```

`input.local.name` is `dockerfile` or `context`. The docs' input reference gives `input.local.name == "."` as an example (from the docs); no source has that name, so a policy written that way refuses the Dockerfile and nothing builds:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local.name == "."
allow if input.image.fullRepo == "docker.io/library/alpine"

decision := {"allow": allow}
$ docker buildx build --progress=plain . 2>&1 | grep -E "^#1 [0-9]|^ERROR"
#1 0.000 checking policy for source local://dockerfile
#1 0.002 policy decision for source local://dockerfile: DENY
ERROR: failed to build: failed to solve: failed to read dockerfile: failed to load LLB: error evaluating the source policy: source "local://dockerfile" not allowed by policy: action DENY
```

`failed to read dockerfile` is the sign that a local rule is wrong: the Dockerfile is the first source checked. The docs' debugging page also shows `"filename": "."` in `input.env`; on this node it is always the Dockerfile's name.

## `print()`

`print()` writes to the policy step's log at the default level, with the file and line in front:

```console runnable
$ cat Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image
	print("image", input.image.ref, "canonical:", input.image.isCanonical)
	input.image.fullRepo == "docker.io/library/alpine"
}

allow if {
	input.http
	print("download", input.http.url, "checksum", input.http.checksum)
	input.http.host == "localhost:8000"
}

decision := {"allow": allow}
$ docker buildx build --progress=plain . 2>&1 | grep "^#1 "
#1 loading policies Dockerfile.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.002 policy decision for source local://dockerfile: ALLOW
#1 0.014 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.016 Dockerfile.rego:9: image docker.io/library/alpine:3.22 canonical: <undefined>
#1 0.017 Dockerfile.rego:9: image docker.io/library/alpine:3.22 canonical: <undefined>
#1 0.017 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.026 checking policy for source local://context
#1 0.028 policy decision for source local://context: ALLOW
#1 0.036 checking policy for source http://localhost:8000/app.txt
#1 0.036 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.038 policy decision for source http://localhost:8000/app.txt: resolve missing fields [http.checksum]
#1 0.039 Dockerfile.rego:9: image docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 canonical: true
#1 0.040 Dockerfile.rego:9: image docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 canonical: true
#1 0.040 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#1 0.051 checking policy for source http://localhost:8000/app.txt
#1 0.053 Dockerfile.rego:15: download http://localhost:8000/app.txt checksum sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03
#1 0.053 policy decision for source http://localhost:8000/app.txt: ALLOW
#1 DONE 0.1s
```

- **A check prints twice while the source has unknown fields**, as both image checks do: Buildx evaluates the policy once to find which unknowns matter and once to decide, and a `print` in a rule body runs each time. The download's second check, with every field known, printed once.
- **A missing field prints `<undefined>`**: the image by tag has no `isCanonical`. In the check by digest it is `true`.
- **Printing a field fetches it.** The download's rule only compares `host`, but it prints `input.http.checksum`, so Buildx treated the checksum as needed: `resolve missing fields [http.checksum]` and the file was downloaded before the build. Take such a `print` out once the policy works.
- **A print runs only if the rule gets that far.** The HTTP rule starts with `input.http`, so it never printed for an image.

`docker buildx policy eval` never shows print output, with or without Buildx's `--debug` flag:

```console runnable
$ docker buildx policy eval -f Dockerfile http://localhost:8000/app.txt; echo "exit=$?"
exit=0
$ docker buildx --debug policy eval http://localhost:8000/app.txt 2>&1 | sed -E "s/^time=\"[^\"]*\" //" | head -n 20
```

Use a build with `--progress=plain` to see it.

## What Rego can do in a policy

Buildx compiles policies with a fixed list of OPA's built-in functions (`builtins.go`, from the source): comparisons, arithmetic and bitwise operators, strings, regular expressions, globs, templates, sets, arrays and objects, JSON and YAML, Base64, hex and URL encoding, time, `semver`, `units.parse`, UUIDs, `rand.intn` and `print`. Nothing that reaches out is in it:

```console runnable
$ grep -n http.send r1/Dockerfile.rego; docker buildx build r1 2>&1 | grep ERROR
9:	resp := http.send({"method": "GET", "url": "http://localhost:8000/approved.json"})
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: r1/Dockerfile.rego:9: rego_type_error: undefined function http.send
$ grep -n net. r2/Dockerfile.rego; docker buildx build r2 2>&1 | grep ERROR
7:	count(net.lookup_ip_addr("localhost")) > 0
ERROR: failed to build: failed to evaluate policy caps: 1 error occurred: r2/Dockerfile.rego:7: rego_type_error: undefined function net.lookup_ip_addr
```

`rego_type_error: undefined function` is a compile error, so the build stops before its first source. A policy's data comes from the input, from the files it is made of, or from `load_json`. Time functions are in the list, so a policy can depend on the clock:

```console runnable
$ cat r4/Dockerfile.rego
package docker

default allow := false

allow if input.local

allow if {
	input.image
	day := time.weekday(time.now_ns())
	print("today is", day, "- build at", time.format(time.now_ns()))
	not day in {"Saturday", "Sunday"}
}

decision := {"allow": allow}
$ docker buildx build --progress=plain r4 2>&1 | grep -E "today is|ERROR" | head -n 2
#1 0.013 r4/Dockerfile.rego:10: today is Wednesday - build at 2026-09-30T14:51:01.056874135Z
#1 0.036 r4/Dockerfile.rego:10: today is Wednesday - build at 2026-09-30T14:51:01.079010552Z
```

The same build is allowed on a Wednesday and refused on a Saturday, which makes it hard to reproduce: use this only for rules that are meant to change, such as a freeze window.

Buildx adds its own functions. `load_json`, `verify_git_signature` and `pin_image` are in the docs' *Built-in functions* page. Three more Go functions, `verify_http_pgp_signature`, `artifact_attestation` and `github_attestation`, and the Rego helpers in `builtins.rego` (`docker_github_builder`, `docker_github_builder_tag`, `docker_github_builder_signature`, `docker_github_builder_bundle`, `github_release_attestation`) are only in the source. The next lesson uses the signature ones.

### Where `load_json` reads from

`load_json(PATH)` reads a JSON file and returns its value. It reads at most 4 MiB (`p.readFile(string(path), 4*1024*1024)` in `funcs.go`, from the source), so a bigger file is cut off and no longer parses:

```console runnable
$ cat j/approved.json j/Dockerfile.rego
{"images": ["docker.io/library/alpine"], "hosts": ["localhost:8000"]}
package docker

approved := load_json("approved.json")

default allow := false

allow if input.local
allow if input.image.fullRepo in approved.images
allow if input.http.host in approved.hosts

decision := {"allow": allow}
$ docker buildx build --progress=plain j 2>&1 | grep -E "policy decision|ERROR"
#1 0.001 policy decision for source local://dockerfile: ALLOW
#1 0.012 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.021 policy decision for source local://context: ALLOW
#1 0.030 policy decision for source http://localhost:8000/app.txt: ALLOW
#1 0.030 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
```

The docs say paths are "relative to policy directory" (from the docs). They are relative to the **build context's root**, through the same file system as `filename=`. A policy in `policies/` next to its list:

```console runnable
$ ls j/policies; grep load_json j/policies/strict.rego
list.json
strict.rego
approved := load_json("policies/list.json")
$ docker buildx build --progress=plain --policy reset=true,filename=policies/strict.rego j 2>&1 | grep -E "loading policies|ERROR" | head -n 2
#1 loading policies policies/strict.rego
$ grep load_json j/policies/relative.rego; docker buildx build --policy reset=true,filename=policies/relative.rego j 2>&1 | grep ERROR | head -n 1
approved := load_json("list.json")
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ grep load_json j/policies/outside.rego; docker buildx build --policy reset=true,filename=policies/outside.rego j 2>&1 | grep ERROR | head -n 1
approved := load_json("../outside.json")
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
$ grep load_json j/policies/broken.rego; docker buildx build --policy reset=true,filename=policies/broken.rego j 2>&1 | grep ERROR | head -n 1
approved := load_json("broken.json")
#1 ERROR: failed to solve: alpine:3.22: failed to resolve source metadata for docker.io/library/alpine:3.22: could not resolve image due to policy: source "docker-image://docker.io/library/alpine:3.22" not allowed by policy: action DENY
```

- **`policies/list.json`**, the path from the context's root, worked.
- **`list.json`**, next to the policy, is not found, and **the build says nothing about it**: the image is simply refused. A built-in function that fails makes the expression undefined, the rules that use `approved` never match, and `default allow := false` decides. Even the debug log has no line about the file:

```console runnable
$ docker buildx build --progress=plain --policy reset=true,filename=policies/relative.rego,log-level=debug j 2>&1 | grep -iE "load_json|list.json|failed opening" | head -n 3
```

- **`../outside.json`** is outside the context and **`broken.json`** is not valid JSON: the same silent refusal.

`docker buildx policy eval` reads the same paths from the **current folder**, so it agrees with a build only when you run it from the context's root:

```console runnable
$ cd j && docker buildx policy eval docker-image://alpine:3.22 && echo allowed; cd policies && docker buildx policy eval -f strict docker-image://alpine:3.22
allowed
ERROR: policy denied
```

From `j/policies`, `policies/list.json` does not exist, and `eval` refused alpine.

## `docker buildx policy eval`

`eval` checks one source against a policy without building. Its flags:

| Flag | Meaning |
| --- | --- |
| `-f`, `--file NAME` | The policy is `NAME.rego` in the current folder; default `Dockerfile`. `-` reads the policy from standard input. `--filename` is a hidden, deprecated name for the same flag ("Deprecated: use --file instead", from the source). |
| `--print` | Print the input instead of evaluating. No policy file is read. |
| `--fields LIST` | With `--print`, fetch these unknown fields first. |
| `--platform P` | The platform for an image; default the builder's first. |

`eval` has no `--builder` of its own: `docker buildx --builder NAME policy eval …` picks the builder whose BuildKit fetches metadata.

### How it reads a source

```console runnable
$ docker buildx policy eval --print .
{
  "local": {
    "name": "context"
  }
}
$ docker buildx policy eval --print Dockerfile
{
  "local": {
    "name": "context"
  }
}
$ docker buildx policy eval --print alpine:3.22
ERROR: invalid local path alpine:3.22: stat alpine:3.22: no such file or directory
$ docker buildx policy eval --print docker-image://alpine
INFO: unresolved fields: image.checksum, image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
{
  "image": {
    "ref": "docker.io/library/alpine:latest",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "tag": "latest",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
```

Only `docker-image://`, `git://`, `http://` and `https://` are sources; anything else is taken as a local path. Any existing path, even the file `Dockerfile`, is `local://context`, and a missing one is an error: an image reference needs the `docker-image://` prefix. Without a tag, `latest` is added, as Docker does. `INFO: unresolved fields` goes to standard error, which is why the next commands hide it with `2>/dev/null`.

```console runnable
$ docker buildx policy eval --print docker-image://alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
INFO: unresolved fields: image.env, image.hasProvenance, image.labels, image.provenance, image.signatures, image.user, image.volumes, image.workingDir
{
  "image": {
    "ref": "docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "isCanonical": true,
    "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
  }
}
$ docker buildx policy eval --print docker-image://alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 2>/dev/null
{
  "image": {
    "ref": "docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "tag": "3.22",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64",
    "isCanonical": true,
    "checksum": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"
  }
}
$ docker buildx policy eval --print docker-image://localhost:5000/lab/app:1.0 2>/dev/null
{
  "image": {
    "ref": "localhost:5000/lab/app:1.0",
    "host": "localhost:5000",
    "repo": "localhost:5000/lab/app",
    "fullRepo": "localhost:5000/lab/app",
    "tag": "1.0",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
$ docker buildx policy eval --print docker-image://ghcr.io/org/team/app:2.1 2>/dev/null
{
  "image": {
    "ref": "ghcr.io/org/team/app:2.1",
    "host": "ghcr.io",
    "repo": "ghcr.io/org/team/app",
    "fullRepo": "ghcr.io/org/team/app",
    "tag": "2.1",
    "platform": "linux/arm64",
    "os": "linux",
    "arch": "arm64"
  }
}
```

- **A digest** sets `isCanonical: true` and `checksum` without any network access; with only a digest there is no `tag`.
- **`repo`** is `alpine` for Docker Hub's official images and the full name everywhere else. The docs' input reference writes `input.image.repo == "library/alpine"` in one example (from the docs); no image has that value. Compare `fullRepo`.
- **Nothing was fetched**: `localhost:5000` has no registry running, and `--print` did not need one.

```console runnable
$ docker buildx policy eval --print --platform linux/arm/v7 docker-image://alpine:3.22 2>/dev/null
{
  "image": {
    "ref": "docker.io/library/alpine:3.22",
    "host": "docker.io",
    "repo": "alpine",
    "fullRepo": "docker.io/library/alpine",
    "tag": "3.22",
    "platform": "linux/arm/v7",
    "os": "linux",
    "arch": "arm",
    "variant": "v7"
  }
}
$ docker buildx policy eval --print --platform windows/amd64 docker-image://alpine:3.22 2>/dev/null | grep -E "platform|os|arch"
    "host": "docker.io",
    "platform": "windows/amd64",
    "os": "windows",
    "arch": "amd64"
```

`platform` is split into `os`, `arch` and `variant`. Any platform is accepted; nothing checks that the image has it until a field is fetched.

Downloads:

```console runnable
$ docker buildx policy eval --print "http://localhost:8000/app.txt?arch=arm64&tag=a&tag=b"
INFO: unresolved fields: http.checksum
{
  "http": {
    "url": "http://localhost:8000/app.txt?arch=arm64\u0026tag=a\u0026tag=b",
    "schema": "http",
    "host": "localhost:8000",
    "path": "/app.txt",
    "query": {
      "arch": [
        "arm64"
      ],
      "tag": [
        "a",
        "b"
      ]
    }
  }
}
$ docker buildx policy eval --print http://admin:secret@localhost:8000/app.txt
INFO: unresolved fields: http.checksum
{
  "http": {
    "url": "http://admin:secret@localhost:8000/app.txt",
    "schema": "http",
    "host": "localhost:8000",
    "path": "/app.txt"
  }
}
$ docker buildx policy eval --print --fields http.checksum http://localhost:8000/app.txt
{
  "http": {
    "url": "http://localhost:8000/app.txt",
    "schema": "http",
    "host": "localhost:8000",
    "path": "/app.txt",
    "checksum": "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  }
}
$ docker buildx policy eval --print --fields http.checksum,image.checksum,http.size http://localhost:8000/app.txt
WARNING: invalid fields: image.checksum, http.size
{
  "http": {
    "url": "http://localhost:8000/app.txt",
    "schema": "http",
    "host": "localhost:8000",
    "path": "/app.txt",
    "checksum": "sha256:5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  }
}
```

- **`query`** maps each parameter to a list of values, since a parameter can repeat. `\u0026` in `url` is `&`, escaped by Go's JSON encoder.
- **Credentials in the URL** stay in `url`, printed as they are, and there is no `hasAuth` field, although the docs list one (from the docs). Keep credentials out of URLs; the next lesson looks at `hasAuth` again.
- **`--fields http.checksum`** downloaded the file and filled in its SHA-256; the `INFO` line is gone because nothing is left unresolved.
- **A field that does not apply**, or does not exist, gets `WARNING: invalid fields`.

Git:

```console runnable
$ docker buildx policy eval --print https://github.com/moby/buildkit.git#v0.26.1:docs
INFO: unresolved fields: git.branch, git.checksum, git.commit, git.commitChecksum, git.isAnnotatedTag, git.isSHA256, git.ref, git.tag, git.tagName
{
  "git": {
    "schema": "https",
    "host": "github.com",
    "remote": "https://github.com/moby/buildkit.git",
    "fullURL": "https://github.com/moby/buildkit.git#v0.26.1:docs",
    "subDir": "docs"
  }
}
$ docker buildx policy eval --print https://github.com/moby/buildkit
INFO: unresolved fields: http.checksum
{
  "http": {
    "url": "https://github.com/moby/buildkit",
    "schema": "https",
    "host": "github.com",
    "path": "/moby/buildkit"
  }
}
$ docker buildx policy eval --print https://example.com/tools/repo
INFO: unresolved fields: http.checksum
{
  "http": {
    "url": "https://example.com/tools/repo",
    "schema": "https",
    "host": "example.com",
    "path": "/tools/repo"
  }
}
$ docker buildx policy eval --print git://localhost/repo.git#v1.0.1
INFO: unresolved fields: git.branch, git.checksum, git.commit, git.commitChecksum, git.isAnnotatedTag, git.isSHA256, git.ref, git.tag, git.tagName
{
  "git": {
    "schema": "https",
    "host": "localhost",
    "remote": "https://localhost/repo.git"
  }
}
```

- **An `https://` URL is Git** if its path ends in `.git`; `#REF:DIR` fills `fullURL` and `subDir`. Without `.git`, `https://github.com/moby/buildkit` and `https://example.com/tools/repo` are plain downloads, with `http` fields.
- **`git://` URLs come out wrong in `eval`**: `schema` `https` and `remote` `https://localhost/repo.git`, where the real build above showed `git` and `git://localhost/repo.git`. `parseSource` in `commands/policy/eval.go` sets the `git.fullurl` attribute that carries the original URL only for `https://` Git URLs (from the source), so trust a build's debug log for `git://` sources.

### Its answers

The folder's `Dockerfile.rego` allows local inputs and alpine, with a message for other images:

```console runnable
$ docker buildx policy eval .; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://alpine:3.22; echo "exit=$?"
exit=0
$ docker buildx policy eval docker-image://busybox:1.37; echo "exit=$?"
ERROR: policy denied: docker.io/library/busybox is not an approved image
exit=1
$ docker buildx policy eval http://localhost:8000/app.txt; echo "exit=$?"
ERROR: policy denied
exit=1
```

Allowed: nothing printed, exit 0. Refused: `ERROR: policy denied:` with the messages joined by `; `, exit 1, or `ERROR: policy denied` alone when the policy gives no message.

```console runnable
$ cat app.Dockerfile.rego
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo == "docker.io/library/busybox"
allow if {
	input.http.host == "localhost:8000"
	print("download", input.http.path, "for", input.env.filename)
}

decision := {"allow": allow}
$ docker buildx policy eval -f app.Dockerfile docker-image://busybox:1.37; echo "exit=$?"
exit=0
$ docker buildx policy eval --filename app.Dockerfile docker-image://alpine:3.22; echo "exit=$?"
ERROR: policy denied
exit=1
$ docker buildx policy eval -f app.Dockerfile.rego .
ERROR: failed to read policy file app.Dockerfile.rego.rego: open app.Dockerfile.rego.rego: no such file or directory
$ cd /tmp && docker buildx policy eval docker-image://alpine:3.22
ERROR: failed to read policy file Dockerfile.rego: open Dockerfile.rego: no such file or directory
$ docker buildx policy eval -f - docker-image://busybox:1.37 < app.Dockerfile.rego; echo "exit=$?"
exit=0
```

- **`-f`** names the Dockerfile, not the policy: `.rego` is always added.
- **The policy is read from the current folder**, never from a context, so `eval` in `/tmp` found nothing.
- **`-f -`** reads the policy from standard input.
- **`input.env` has only `filename`** in `eval` (the base of `-f`, or `stdin`). No `target`, no `args`: rules that depend on them cannot be checked with `eval`; use `policy test` with an `env` in the input, or a build.

## `docker buildx policy test`

`policy test PATH` runs the `test_` rules in `*_test.rego` files against a policy. It has two options (from the reference):

| Option | Default | Meaning |
| --- | --- | --- |
| `--filename NAME` | `Dockerfile` | "Name of the Dockerfile to validate": the policy is `NAME.rego` in the current folder. |
| `--run TEXT` | | "Run only tests with name containing this substring" |

The folder for this part:

```console runnable
$ ls -R
.:
Dockerfile.rego
Dockerfile_test.rego
app.Dockerfile.rego
tests

./tests:
registries_test.rego
$ cat Dockerfile_test.rego tests/registries_test.rego
package docker

test_alpine_allowed if {
	decision.allow with input as {"image": {"fullRepo": "docker.io/library/alpine"}}
}

test_busybox_denied if {
	result := decision with input as {"image": {"fullRepo": "docker.io/library/busybox"}}
	not result.allow
	"docker.io/library/busybox is not an approved image" in result.deny_msg
}

test_context_allowed if {
	decision.allow with input as {"local": {"name": "context"}}
}
package docker

test_ghcr_denied if {
	not decision.allow with input as {"image": {"fullRepo": "ghcr.io/org/app"}}
}

test_forgot_field if {
	decision.allow with input as {"image": {"repo": "alpine"}}
}
$ docker buildx policy test .; echo "exit=$?"
test_alpine_allowed: PASS (allow=true)
test_busybox_denied: PASS (allow=false, deny_msg=docker.io/library/busybox is not an approved image)
test_context_allowed: PASS (allow=true)
exit=0
```

- **`PASS (allow=…, deny_msg=…)`**: the test rule was true. Buildx also evaluated `decision` with the test's input and prints what it gave.
- **Only 3 tests ran.** `tests/registries_test.rego` was skipped: `PATH` is one folder, read without its subfolders. The docs' testing page says "The test runner discovers all `*_test.rego` files recursively" (from the docs); `LoadTestModules` skips every directory (from the source).

```console runnable
$ docker buildx policy test --run denied .; echo "exit=$?"
test_busybox_denied: PASS (allow=false, deny_msg=docker.io/library/busybox is not an approved image)
exit=0
$ docker buildx policy test --run alpine_allowed .; echo "exit=$?"
test_alpine_allowed: PASS (allow=true)
exit=0
$ docker buildx policy test --run nothing-matches .; echo "exit=$?"
ERROR: no tests found
exit=1
```

`--run` keeps tests whose name contains the text; matching none is an error with exit 1.

The subfolder, and one file in it:

```console runnable
$ docker buildx policy test tests; echo "exit=$?"
test_forgot_field: FAIL (allow=true)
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
  "allow": true
}
missing_input: input.local
test_ghcr_denied: PASS (allow=false, deny_msg=ghcr.io/org/app is not an approved image)
exit=1
$ docker buildx policy test tests/registries_test.rego; echo "exit=$?"
test_forgot_field: FAIL (allow=true)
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
  "allow": true
}
missing_input: input.local
test_ghcr_denied: PASS (allow=false, deny_msg=ghcr.io/org/app is not an approved image)
exit=1
```

- **The policy still came from the current folder**: `test_ghcr_denied` printed `Dockerfile.rego`'s message. `PATH` selects test files only; the policy is always `--filename` plus `.rego` in the folder you run from.
- **`test_forgot_field` failed with `allow=true`**, which looks like a contradiction. The test gave only `{"image": {"repo": "alpine"}}`, and the policy compares `fullRepo`, so inside the test `decision.allow` was false. The `input:` printed below is not the test's input: **the test runner completes image inputs** (`resolveTestInput`, from the source). It parsed `alpine` as a reference, filled in `ref`, `host`, `fullRepo` and the platform, and evaluated `decision` with that, which allowed it.
- **`missing_input`** lists the `input.` paths the policy reads that the completed input lacks: here `input.local`, harmless.
- **Exit 1** when any test fails.

The same with a `ref`, completed the same way:

```console runnable
$ cat tests/registries_test.rego; docker buildx policy test tests; echo "exit=$?"
package docker

test_ref_only if {
	decision.allow with input as {"image": {"ref": "alpine:3.22"}}
}
test_ref_only: FAIL (allow=true)
input:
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
decision:
{
  "allow": true
}
missing_input: input.local
exit=1
```

So read a FAIL this way: the test itself used exactly the object after `with input as`; the `input:` and `decision:` shown are what a real build of that reference would see. When they disagree, the test's object lacks a field the policy reads. When the policy reads fields that need the registry, such as `checksum` or `labels`, the runner fetches them for real, so such tests need network access.

`--filename` tests another policy, and compiles every test file in `PATH` against it:

```console runnable
$ docker buildx policy test --filename app.Dockerfile --run context .; echo "exit=$?"
ERROR: compile: 1 error occurred: Dockerfile_test.rego:10: rego_type_error: undefined ref: result.deny_msg
	result.deny_msg
	       ^
	       have: "deny_msg"
	       want (one of): ["allow"]
exit=1
```

`Dockerfile_test.rego` uses `deny_msg`, which `app.Dockerfile.rego` does not define, so nothing ran, not even the one test `--run` selected. Keep the tests of each policy in a folder of their own. An absolute `PATH` is refused, because the runner reads from the current folder:

```console runnable
$ mkdir -p /home/learner/lab/empty && docker buildx policy test /home/learner/lab/empty; echo "exit=$?"
ERROR: stat /home/learner/lab/empty: stat /home/learner/lab/empty: invalid argument
exit=1
```

## Checking what `RUN` downloads: `exec.proxy`

Everything so far checks what the Dockerfile names: images, `ADD` downloads, Git repositories. A `RUN` step that runs `wget` or `apk add` reaches the network on its own, and no policy saw it. BuildKit 0.31 added a way to check that too. It is not in the docs yet; what follows is from the Buildx and BuildKit source and this node, and it may change.

A policy turns it on by returning `caps: {"exec.proxy": true}` from the caps request. BuildKit then runs every `RUN` step with an HTTP(S) proxy of its own and asks the policy about each request. The node's address is used for the lab server, because the proxy runs in a network namespace of its own where `localhost` is not the node:

```console runnable
$ ip -4 -o addr show eth0 | awk "{print \$4}"
172.19.0.3/16
$ cat Dockerfile Dockerfile.rego
FROM alpine:3.22
RUN wget -qO- http://172.19.0.3:8000/app.txt; wget -qO- http://172.19.0.3:8000/other.txt; echo "exit=$?"
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo == "docker.io/library/alpine"
allow if input.http.path == "/app.txt"

decision := {"allow": allow, "caps": {"exec.proxy": true}}
$ docker buildx build --no-cache --progress=plain . 2>&1 | grep -E "^#1 |^#6 "
#1 loading policies Dockerfile.rego
#1 ...
#1 loading policies Dockerfile.rego
#1 0.000 policy enabled network proxy
#1 0.002 checking policy for source local://dockerfile
#1 0.003 policy decision for source local://dockerfile: ALLOW
#1 0.009 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.010 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.014 checking policy for source local://context
#1 0.015 policy decision for source local://context: ALLOW
#1 0.020 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.022 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#1 0.104 checking policy for source http://172.19.0.3:8000/app.txt
#1 0.106 policy decision for source http://172.19.0.3:8000/app.txt: ALLOW
#1 0.108 checking policy for source http://172.19.0.3:8000/other.txt
#1 0.109 policy decision for source http://172.19.0.3:8000/other.txt: DENY
#1 DONE 0.2s
#6 [2/2] RUN wget -qO- http://172.19.0.3:8000/app.txt; wget -qO- http://172.19.0.3:8000/other.txt; echo "exit=$?"
#6 0.080 hello
#6 0.082 wget: server returned error: HTTP/1.1 403 Forbidden
#6 0.082 exit=1
#6 0.089 proxy network requests:
#6 0.089 - GET http://172.19.0.3:8000/app.txt -> 200
#6 DONE 0.1s
```

- **`policy enabled network proxy`** confirms the capability, right after loading.
- **Each request is a source**: `http://172.19.0.3:8000/app.txt` was allowed and `other.txt` refused, with the same log lines as an `ADD`. They are logged under the policy step `#1`, although they happen while step `#6` runs.
- **A refused request gets `403 Forbidden`** from the proxy, and the step carries on: here `wget`'s failure became `exit=1` in the script, so the build did not stop. Make a step fail on a refused download with `set -e` or `&&`.
- **`proxy network requests:`** lists what went through the proxy with its status, printed at the end of the step. The refused request is not in it.

The same Dockerfile without `caps`:

```console runnable
$ docker buildx build --no-cache --progress=plain . 2>&1 | grep -E "^#1 [0-9.]+ (checking|policy)|^#6 [0-9]"
#1 0.000 checking policy for source local://dockerfile
#1 0.001 policy decision for source local://dockerfile: ALLOW
#1 0.003 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.005 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.009 checking policy for source local://context
#1 0.010 policy decision for source local://context: ALLOW
#1 0.012 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.013 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#6 0.088 hello
#6 0.088 other
#6 0.088 exit=0
```

No check for either request, and both files arrived. How the step reaches the proxy:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN env | grep -i _proxy= | sort; grep -A1 "buildkit proxy CA begin" /etc/ssl/certs/ca-certificates.crt; wget -qO- http://localhost:8000/app.txt; wget -qO- http://127.0.0.1:8000/app.txt; true
RUN grep -c "buildkit proxy CA" /etc/ssl/certs/ca-certificates.crt || true
$ docker buildx build --no-cache --progress=plain . 2>&1 | grep -E "^#[67] [0-9]"
#6 0.021 ALL_PROXY=http://10.89.0.5:46817
#6 0.021 HTTPS_PROXY=http://10.89.0.5:46817
#6 0.021 HTTP_PROXY=http://10.89.0.5:46817
#6 0.021 NO_PROXY=127.0.0.1,localhost,::1
#6 0.021 all_proxy=http://10.89.0.5:46817
#6 0.021 http_proxy=http://10.89.0.5:46817
#6 0.021 https_proxy=http://10.89.0.5:46817
#6 0.021 no_proxy=127.0.0.1,localhost,::1
#6 0.024 # buildkit proxy CA begin
#6 0.024 -----BEGIN CERTIFICATE-----
#6 0.026 wget: server returned error: HTTP/1.1 502 Bad Gateway
#6 0.027 wget: server returned error: HTTP/1.1 502 Bad Gateway
#6 0.031 proxy network requests:
#6 0.031 - GET http://localhost:8000/app.txt -> 502
#6 0.031 - GET http://127.0.0.1:8000/app.txt -> 502
#7 0.045 2
```

- **The proxy variables**, upper and lower case, point to the proxy in its namespace, with `NO_PROXY` for the loopback addresses. A program that ignores them, or makes raw TCP connections, bypasses the proxy and is not checked.
- **A CA certificate** is added to `/etc/ssl/certs/ca-certificates.crt` between `# buildkit proxy CA begin` and `end` lines. The proxy decrypts HTTPS with certificates signed by it, so it can check the full URL of an HTTPS request, not only the host.
- **`localhost` gets `502 Bad Gateway`**: busybox `wget` sent it to the proxy despite `NO_PROXY`, and in the proxy's namespace nothing listens on port 8000.

The CA and the variables exist only while a step runs:

```console runnable
$ cat Dockerfile.rego Dockerfile
package docker

decision := {"allow": true, "caps": {"exec.proxy": true}}
FROM alpine:3.22
RUN grep -c "buildkit proxy CA" /etc/ssl/certs/ca-certificates.crt
$ docker buildx build --no-cache --progress=plain -t lab/proxyca . 2>&1 | grep "^#6 "
#6 [2/2] RUN grep -c "buildkit proxy CA" /etc/ssl/certs/ca-certificates.crt
#6 0.031 2
#6 DONE 0.0s
$ docker run --rm lab/proxyca sh -c "grep -c \"buildkit proxy CA\" /etc/ssl/certs/ca-certificates.crt; env | grep -ci proxy"
0
0
```

Two marker lines during the step, none in the image.

### HTTPS, and a trap in `host`

`apk add` fetches its index and packages over HTTPS. A policy that allows only Alpine's CDN, for Alpine 3.22:

```console runnable
$ cat Dockerfile Dockerfile.rego
FROM alpine:3.22
RUN apk add --no-cache jq >/dev/null && jq --version
package docker

default allow := false

allow if input.local
allow if input.image.fullRepo == "docker.io/library/alpine"
allow if {
	input.http.schema == "https"
	input.http.host == "dl-cdn.alpinelinux.org:443"
	startswith(input.http.path, "/alpine/v3.22/")
}

decision := {"allow": allow, "caps": {"exec.proxy": true}}
$ docker buildx build --no-cache --progress=plain --policy log-level=debug . 2>&1 | sed -n "/checking policy for source https/,/^#1 [0-9.]* }/p" | head -n 16
#1 0.157 checking policy for source https://dl-cdn.alpinelinux.org:443/alpine/v3.22/main/aarch64/APKINDEX.tar.gz
#1 0.157 policy input: {
#1 0.157   "env": {
#1 0.157     "filename": "Dockerfile",
#1 0.157     "depth": 0
#1 0.157   },
#1 0.157   "http": {
#1 0.157     "url": "https://dl-cdn.alpinelinux.org:443/alpine/v3.22/main/aarch64/APKINDEX.tar.gz",
#1 0.157     "schema": "https",
#1 0.157     "host": "dl-cdn.alpinelinux.org:443",
#1 0.157     "path": "/alpine/v3.22/main/aarch64/APKINDEX.tar.gz"
#1 0.157   }
#1 0.157 }
#1 0.000 checking policy for source https://dl-cdn.alpinelinux.org:443/alpine/v3.22/community/aarch64/APKINDEX.tar.gz
#1 0.000 policy input: {
#1 0.000   "env": {
$ docker buildx build --no-cache --progress=plain . 2>&1 | grep -E "^#6 [0-9]"
#6 9.815 jq-1.8.2
#6 9.822 proxy network requests:
#6 9.822 - GET https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64/APKINDEX.tar.gz -> 200
#6 9.822 - GET https://dl-cdn.alpinelinux.org/alpine/v3.22/community/aarch64/APKINDEX.tar.gz -> 200
#6 9.822 - GET https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64/oniguruma-6.9.10-r0.apk -> 200
#6 9.822 - GET https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64/jq-1.8.2-r0.apk -> 200
```

The source the proxy checks always carries the port: `https://dl-cdn.alpinelinux.org:443/…`, so `input.http.host` is `dl-cdn.alpinelinux.org:443`, while `proxy network requests` prints the URL without it. With the host written without the port:

```console runnable
$ grep host Dockerfile.rego; docker buildx build --no-cache --progress=plain . 2>&1 | grep -E "^#6 [0-9]|^ERROR" | head -n 6
	input.http.host == "dl-cdn.alpinelinux.org"
#6 0.083 WARNING: fetching https://dl-cdn.alpinelinux.org/alpine/v3.22/main: Permission denied
#6 0.133 WARNING: fetching https://dl-cdn.alpinelinux.org/alpine/v3.22/community: Permission denied
#6 0.133 ERROR: unable to select packages:
#6 0.133   jq (no such package):
#6 0.133     required by: world[jq]
ERROR: failed to build: failed to solve: process "/bin/sh -c apk add --no-cache jq >/dev/null && jq --version" did not complete successfully: exit code: 1
```

Every request was refused, and `apk` reported it as `Permission denied` for each repository and then `no such package`. A download in `ADD` has no port in `host` unless the URL has one, so a rule written for `ADD` does not fit `RUN`; compare the host without the port, for example with `split(input.http.host, ":")[0]`.

`caps` accepts only known names:

```console runnable
$ cat Dockerfile.rego; docker buildx build . 2>&1 | grep ERROR
package docker

decision := {"allow": true, "caps": {"exec.network": true}}
ERROR: failed to build: failed to evaluate policy caps: unknown policy cap "exec.network"
```

On a BuildKit older than 0.31 the build fails with `network proxy requested by policy is not supported by the current BuildKit daemon, please upgrade to version v0.31+` (from the source, `applyPolicyCaps` in `build/opt.go`, which also logs `policy enabled network proxy`).

## Buildx's own default policy

Buildx embeds one more policy, `default.rego` (from the source). It is off unless the environment variable `BUILDX_DEFAULT_POLICY` is true; a comment in `policy/default.go` says "It is opt-in for now; a future release may flip the default to on" (from the source). It checks only images that Docker publishes and that a build may pull on its own: `docker/dockerfile` and `docker/dockerfile-upstream` (the frontend from a `# syntax` line), `docker/buildkit-syft-scanner` (the SBOM scanner) and `moby/buildkit`. For their tagged releases it requires a verified signature from Docker's GitHub Actions builder; an image by digest, and every other image, passes through to your policies.

```console runnable
$ BUILDX_DEFAULT_POLICY=1 docker buildx build --progress=plain . 2>&1 | grep -E "^#1 "
#1 loading policies buildx_default_policy.rego
#1 0.000 checking policy for source local://dockerfile
#1 0.004 policy decision for source local://dockerfile: ALLOW
#1 0.008 checking policy for source docker-image://docker.io/library/alpine:3.22 (linux/arm64)
#1 0.014 policy decision for source docker-image://docker.io/library/alpine:3.22 (linux/arm64): ALLOW
#1 0.018 checking policy for source local://context
#1 0.020 policy decision for source local://context: ALLOW
#1 0.024 checking policy for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64)
#1 0.030 policy decision for source docker-image://docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 (linux/arm64): ALLOW
#1 DONE 0.1s
$ BUILDX_DEFAULT_POLICY=1 docker buildx build --progress=plain . 2>&1 | grep -E "^#1 loading"
#1 loading policies buildx_default_policy.rego, Dockerfile.rego
$ BUILDX_DEFAULT_POLICY=1 docker buildx build --progress=plain --policy disabled=true . 2>&1 | grep -c "loading policies"
0
```

- **A folder with no policy** now loads `buildx_default_policy.rego`, and alpine passed it.
- **With a `Dockerfile.rego`**, both are loaded, the default one first, and both must allow each source.
- **`disabled=true`** turns off the default policy too.

## Mistakes to avoid

```mistakes
- **Expecting `strict=true` to require a policy.** A build with no policy file still succeeds; name the policy with `filename=` instead.
- **`input.local.name == "."`.** The names are `dockerfile` and `context`; the build fails at reading the Dockerfile.
- **No `default allow`.** The caps request has no source, `decision` is undefined, and every build fails with `policy returned zero result`.
- **A bare file name in Bake's `policy` list.** Write `"filename=extra.rego"` or `{ filename = "extra.rego" }`.
- **`load_json` next to the policy.** Paths start at the build context's root, and a missing file refuses the build without saying why.
- **A `print` left in.** Printing a field makes Buildx fetch it: a download or a registry request on every build.
- **Trusting `eval` for `git://`.** It shows `https` for them; a build's debug log shows the real input.
- **Tests in subfolders.** `policy test .` reads one folder; run it on each folder.
- **Reading a FAIL's `input:` as the test's input.** The runner completes image inputs; the test used only what follows `with input as`.
- **`host == "example.com"` for a `RUN` download.** Through the proxy the host carries the port, `example.com:443`.
```

## Practice

```quiz
id: strict-no-policy
question: "A CI job builds with `docker buildx build --policy strict=true .` to make sure the repository's policy is applied. Someone deletes `Dockerfile.rego`. What happens?"
options:
  - text: "The build succeeds with no policy: `strict=true` fails only when the builder cannot evaluate policies"
    correct: true
  - "The build fails because no policy was loaded"
  - "The build fails because `strict=true` needs a `filename=`"
  - "Buildx uses the default policy instead"
explain: "Strict mode is checked for each loaded policy, and with none there is nothing to check. `--policy filename=Dockerfile.rego` would fail the build when the file is missing."
```

```quiz
id: local-name-dot
question: "A policy has `allow if input.local.name == \".\"`, copied from the docs, and allows alpine. `docker buildx build .` fails. Where?"
options:
  - text: "At `local://dockerfile`: the local names are `dockerfile` and `context`, so the Dockerfile itself is refused"
    correct: true
  - "At the `FROM` line, because alpine is not pinned"
  - "It does not fail: `.` matches the build context"
  - "At the end, when the context is sent"
explain: "The error is `failed to read dockerfile: … source \"local://dockerfile\" not allowed by policy`. Allow `input.local` as a whole, or compare with `dockerfile` and `context`."
```

```quiz
id: print-fetches
question: "A policy allows downloads from one host and has `print(\"download\", input.http.url, input.http.checksum)` in that rule. What does the print change?"
options:
  - text: "Buildx now downloads each file during the policy check to fill in the checksum it prints"
    correct: true
  - "Nothing: print only writes to the log"
  - "The build fails, because checksum is unknown"
  - "The checksum prints as `<undefined>`"
explain: "Any field a rule reads counts as needed, a print's arguments included, so the debug log shows `resolve missing fields [http.checksum]`."
```

```quiz
id: load-json-root
question: "`policies/release.rego` calls `load_json(\"allowed.json\")`, and `allowed.json` is next to it in `policies/`. The build uses `--policy reset=true,filename=policies/release.rego`. What happens?"
options:
  - text: "Every image the list should allow is refused, with no message about the file: the path is read from the context's root, where there is no `allowed.json`"
    correct: true
  - "It works: paths are relative to the policy's folder"
  - "The build fails with `failed opening file`"
  - "Buildx falls back to an empty list and allows everything"
explain: "Write `load_json(\"policies/allowed.json\")`. A failing built-in function makes the rules that use it undefined, so `default allow := false` decides, silently."
```

```quiz
id: bake-policy-string
question: "A Bake target has `policy = [\"extra.rego\"]`, as in the docs. What does `docker buildx bake` do?"
options:
  - text: "Fails to parse the file with `invalid value extra.rego`: each string is read like a `--policy` value, which needs `filename=`"
    correct: true
  - "Loads `extra.rego` together with `Dockerfile.rego`"
  - "Loads only `extra.rego`"
  - "Ignores the attribute"
explain: "Write `policy = [\"filename=extra.rego\"]` or an object, `{ filename = \"extra.rego\" }`. Objects also take `reset`, `disabled`, `strict` and `log-level`."
```

```quiz
id: proxy-host-port
question: "A policy returns `caps: {\"exec.proxy\": true}` and has `allow if input.http.host == \"dl-cdn.alpinelinux.org\"`. A `RUN apk add jq` step fails. Why?"
options:
  - text: "Through the proxy, an HTTPS request is checked as `https://dl-cdn.alpinelinux.org:443/…`, so `host` includes `:443` and never matches"
    correct: true
  - "The proxy blocks all HTTPS"
  - "`apk` ignores proxies"
  - "`exec.proxy` needs `--network=host`"
explain: "The proxy decrypts HTTPS and checks the full URL, port included. Compare `split(input.http.host, \":\")[0]`, or the host with the port."
```

```quiz
id: test-fail-allow-true
question: "`docker buildx policy test` prints `test_alpine: FAIL (allow=true)` for `decision.allow with input as {\"image\": {\"repo\": \"alpine\"}}`, and the policy compares `fullRepo`. What is going on?"
options:
  - text: "The test ran with only `repo`, so `fullRepo` was missing and allow was false; the `allow=true` comes from an input the runner completed from the reference"
    correct: true
  - "The runner has a bug and the test passed"
  - "`with input as` merges into the real input"
  - "`allow=true` is the expected value, and FAIL means the test expected false"
explain: "Give the test every field the policy reads: here `fullRepo`. The printed `input:` shows what a real build of that reference would get."
```

```quiz
id: two-files-one-policy
question: "`main.rego` uses `approved_repos`, defined in `list.rego` in the same package. Which build works?"
options:
  - text: "`--policy reset=true,filename=main.rego,filename=list.rego`"
    correct: true
  - "`--policy reset=true,filename=main.rego --policy filename=list.rego`"
  - "`--policy reset=true,filename=main.rego`, since Buildx loads every file of the package"
  - "Any of them"
explain: "Files in one `--policy` form one policy and are compiled together. Each `--policy` is a separate policy, and `main.rego` alone fails with `var approved_repos is unsafe`."
```

```command
id: policy-eval-fields
question: "Print the policy input for the download http://localhost:8000/app.txt, with its checksum filled in."
accept:
  - docker buildx policy eval --print --fields http.checksum http://localhost:8000/app.txt
  - docker buildx policy eval --fields http.checksum --print http://localhost:8000/app.txt
pattern: '^docker buildx policy eval(?=.* --print( |$))(?=.* --fields(=| )http\.checksum( |$))( (--print|--fields(=| )http\.checksum))+ http://localhost:8000/app\.txt$'
```

```command
id: policy-cwd
question: "Build the context app using only the policy ci/release.rego, which lives in the current folder and not in app."
accept:
  - docker buildx build --policy reset=true,filename=cwd://ci/release.rego app
  - docker buildx build --policy filename=cwd://ci/release.rego,reset=true app
  - docker build --policy reset=true,filename=cwd://ci/release.rego app
  - docker build --policy filename=cwd://ci/release.rego,reset=true app
pattern: '^docker (buildx )?build --policy(=| )(reset=true,filename=cwd://ci/release\.rego|filename=cwd://ci/release\.rego,reset=true) app$'
```

```exercise
id: proxy-allowlist
title: Only Alpine's CDN for RUN
prompt: |
  `~/lab/policy/proxy/Dockerfile` installs a package in a `RUN` step:

  ```dockerfile
  FROM alpine:3.22
  RUN apk add --no-cache jq
  ```

  Write its `Dockerfile.rego` so that it:

  - allows local inputs and `docker.io/library/alpine`
  - turns on the `exec.proxy` capability, so `RUN` steps go through BuildKit's proxy
  - allows a proxied request only over HTTPS, to `dl-cdn.alpinelinux.org` on port 443, for paths under `/alpine/v3.22/`

  The checks build a copy of the folder to see that the proxy is on, and run `docker buildx policy test` with requests to other hosts and paths. They do not need network access.
file: /home/learner/lab/policy/proxy/Dockerfile.rego
lang: rego
starter: |
  package docker

  default allow := false

  allow if input.local
  allow if input.image.fullRepo == "docker.io/library/alpine"

  decision := {"allow": allow}
lint:
  - name: The policy asks for exec.proxy
    match: '"exec\.proxy"\s*:\s*true'
hints:
  - "The capability goes in the decision: `decision := {\"allow\": allow, \"caps\": {\"exec.proxy\": true}}`."
  - "Through the proxy, `input.http.host` is `dl-cdn.alpinelinux.org:443`, with the port."
  - "`startswith(input.http.path, \"/alpine/v3.22/\")` checks the path."
setup: |
  mkdir -p /home/learner/lab/policy/proxy && cd /home/learner/lab/policy/proxy
  [ -f Dockerfile ] || printf 'FROM alpine:3.22\nRUN apk add --no-cache jq\n' > Dockerfile
before: |
  mkdir -p /home/learner/lab/policy/proxy && cd /home/learner/lab/policy/proxy
  [ -f Dockerfile ] || printf 'FROM alpine:3.22\nRUN apk add --no-cache jq\n' > Dockerfile
checks:
  - name: RUN steps get the proxy
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/proxy/Dockerfile.rego "$t/" && printf ''FROM alpine:3.22\nRUN test -n "$HTTPS_PROXY"\n'' > "$t/Dockerfile" && { docker build --no-cache -q "$t" >/dev/null 2>&1 && echo "proxy on" || echo "no proxy"; }; rm -rf "$t"'
    expect: proxy on
  - name: Alpine 3.22 packages are allowed
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/proxy/Dockerfile.rego "$t/" && printf ''package docker\n\ntest_cdn if {\n  decision.allow with input as {"http": {"url": "https://dl-cdn.alpinelinux.org:443/alpine/v3.22/main/aarch64/APKINDEX.tar.gz", "schema": "https", "host": "dl-cdn.alpinelinux.org:443", "path": "/alpine/v3.22/main/aarch64/APKINDEX.tar.gz"}}\n}\n'' > "$t/Dockerfile_test.rego" && cd "$t" && { docker buildx policy test . >/dev/null 2>&1 && echo allowed || echo refused; }; rm -rf "$t"'
    expect: allowed
  - name: Other hosts, versions and plain HTTP are refused
    run: 't=$(mktemp -d) && cp /home/learner/lab/policy/proxy/Dockerfile.rego "$t/" && printf ''package docker\n\ntest_other_host if {\n  not decision.allow with input as {"http": {"url": "https://evil.example:443/alpine/v3.22/main/x.apk", "schema": "https", "host": "evil.example:443", "path": "/alpine/v3.22/main/x.apk"}}\n}\n\ntest_edge if {\n  not decision.allow with input as {"http": {"url": "https://dl-cdn.alpinelinux.org:443/alpine/edge/main/x.apk", "schema": "https", "host": "dl-cdn.alpinelinux.org:443", "path": "/alpine/edge/main/x.apk"}}\n}\n\ntest_plain_http if {\n  not decision.allow with input as {"http": {"url": "http://dl-cdn.alpinelinux.org:80/alpine/v3.22/main/x.apk", "schema": "http", "host": "dl-cdn.alpinelinux.org:80", "path": "/alpine/v3.22/main/x.apk"}}\n}\n'' > "$t/Dockerfile_test.rego" && cd "$t" && { docker buildx policy test . >/dev/null 2>&1 && echo refused || echo "allowed too much"; }; rm -rf "$t"'
    expect: refused
  - name: alpine is still allowed
    run: 'cd /home/learner/lab/policy/proxy && docker buildx policy eval docker-image://alpine:3.22 >/dev/null 2>&1 && echo allowed || echo refused'
    expect: allowed
solution: |
  package docker

  default allow := false

  allow if input.local
  allow if input.image.fullRepo == "docker.io/library/alpine"

  # requests made by RUN steps, through BuildKit's proxy
  allow if {
    input.http.schema == "https"
    input.http.host == "dl-cdn.alpinelinux.org:443"
    startswith(input.http.path, "/alpine/v3.22/")
  }

  decision := {"allow": allow, "caps": {"exec.proxy": true}}
```

```task
id: bake-release-policy
title: A release target that ignores the repository's policy
goal: |
  The button below writes `~/lab/policy/bake` with a `Dockerfile` (`FROM alpine:3.22`), a `Dockerfile.rego` that allows every image, and `policies/release.rego`, which allows only images pinned by digest.

  Write `docker-bake.hcl` in that folder with two targets for the `Dockerfile`:

  - `dev`, which uses the automatic `Dockerfile.rego` and nothing else
  - `release`, which uses only `policies/release.rego`, with `Dockerfile.rego` left out

  Put the policy settings in the Bake file, not on the command line. `docker buildx bake dev` then builds, and `docker buildx bake release` is refused, since alpine is not pinned.
setup: |
  mkdir -p /home/learner/lab/policy/bake/policies && cd /home/learner/lab/policy/bake
  printf 'FROM alpine:3.22\n' > Dockerfile
  printf 'package docker\n\ndefault allow := false\n\nallow if input.local\nallow if input.image\n\ndecision := {"allow": allow}\n' > Dockerfile.rego
  printf 'package docker\n\ndefault allow := false\n\nallow if input.local\nallow if input.image.isCanonical\n\ndecision := {"allow": allow}\n' > policies/release.rego
hints:
  - "A target's `policy` attribute is a list; an object in it takes `filename`, `reset`, `disabled`, `strict` and `log-level`."
  - "`reset = true` leaves the automatic `Dockerfile.rego` out."
  - "`docker buildx bake --print release` shows what Bake made of the attribute."
checks:
  - name: dev builds with the repository's policy
    run: 'cd /home/learner/lab/policy/bake && out=$(docker buildx bake --progress=plain dev 2>&1); if [ $? -eq 0 ] && printf ''%s\n'' "$out" | grep -q "loading policies Dockerfile.rego$"; then echo "dev builds"; else echo "dev: $(printf ''%s\n'' "$out" | grep -m1 -E "loading policies|ERROR")"; fi'
    expect: dev builds
  - name: release loads only policies/release.rego
    run: 'cd /home/learner/lab/policy/bake && docker buildx bake --progress=plain release 2>&1 | grep -m1 -o "loading policies .*" | sed "s/:$//"'
    expect: loading policies policies/release.rego
  - name: release refuses the unpinned alpine
    run: 'cd /home/learner/lab/policy/bake && docker buildx bake release >/dev/null 2>&1 && echo built || echo refused'
    expect: refused
  - name: The settings are in the Bake file
    run: 'cd /home/learner/lab/policy/bake && grep -Eq "reset *= *true" docker-bake.hcl && echo "in the file" || echo "no reset in docker-bake.hcl"'
    expect: in the file
solution: |
  cd /home/learner/lab/policy/bake
  cat > docker-bake.hcl <<'EOF'
  target "dev" {
    dockerfile = "Dockerfile"
  }

  target "release" {
    dockerfile = "Dockerfile"
    policy = [
      { filename = "policies/release.rego", reset = true },
    ]
  }
  EOF
  docker buildx bake dev
  docker buildx bake release || true
  cd /home/learner
```
