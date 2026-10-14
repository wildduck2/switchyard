---
id: build-checks-and-heredocs
title: Build checks and heredocs
summary: "BuildKit reviews every Dockerfile before it builds. Trigger all 22 build checks of BuildKit v0.33 and read why each fires from its source (secret names, constant platforms, the first of two ENTRYPOINTs), check without building and as JSON, fail builds with check=error=true, see where a directive stops working and how the build argument replaces it; then write steps and files with heredocs, and see why quoting a RUN heredoc changes nothing."
minutes: 35
objectives:
  - "Find build check warnings in normal, quiet, debug and `--check` builds, and read them as JSON"
  - "Trigger and fix every build check rule, including the experimental one and those that need .dockerignore or another platform"
  - "Configure checks with `# check=` (skip, error, experimental) and BUILDKIT_DOCKERFILE_CHECK, knowing where a directive is read and which setting wins"
  - "Write RUN heredocs in their three forms (shell, `#!` script, command), with `set -e`, and predict variable expansion"
  - "Create files with COPY and ADD heredocs, with and without expansion, `<<-` and several heredocs at once"
sources:
  - title: Checking your build configuration
    url: https://docs.docker.com/build/checks/
  - title: Build checks reference
    url: https://docs.docker.com/reference/build-checks/
  - title: "Dockerfile reference: here-documents"
    url: https://docs.docker.com/reference/dockerfile/#here-documents
  - title: "Dockerfile reference: check directive"
    url: https://docs.docker.com/reference/dockerfile/#check
  - title: "docker buildx build: --call"
    url: https://docs.docker.com/reference/cli/docker/buildx/build/#call
resources:
  - title: "JSONArgsRecommended"
    url: https://docs.docker.com/reference/build-checks/json-args-recommended/
    kind: reference
    note: "The rule behind the most common warning, with the signal-handling reason it exists."
  - title: "LegacyKeyValueFormat"
    url: https://docs.docker.com/reference/build-checks/legacy-key-value-format/
    kind: reference
    note: "Why ENV KEY value is deprecated in favour of ENV KEY=value."
  - title: "Introduction to heredocs in Dockerfiles"
    url: https://www.docker.com/blog/introduction-to-heredocs-in-dockerfiles/
    kind: article
    note: "The Docker blog post that introduced heredocs, with examples for scripts and inline files."
  - title: "hadolint"
    url: https://github.com/hadolint/hadolint
    kind: tool
    note: "A second opinion: lints Dockerfile structure and runs ShellCheck on RUN commands."
  - title: "BuildKit: frontend/dockerfile/linter/ruleset.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/frontend/dockerfile/linter/ruleset.go
    kind: reference
    note: "Every rule, its message and its link, and the one rule without a page."
  - title: "BuildKit: frontend/dockerfile/dockerfile2llb/validations.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/frontend/dockerfile/dockerfile2llb/validations.go
    kind: reference
    note: "When each rule fires: the secret name words, the reserved stage names, the platform in a stage name."
---

BuildKit can review a Dockerfile before it builds anything. "Build checks are a feature introduced in Dockerfile 1.8. It lets you validate your build configuration and conduct a series of checks prior to executing your build" (from the docs). This lesson runs every check BuildKit v0.33 has, on Docker 29.8.1, then writes steps and files with heredocs.

## Warnings in every build

The checks run on every build, without any flag. A Dockerfile with four mistakes, the same one the practice exercise starts from:

```console runnable
$ cat -n Dockerfile
     1	FROM alpine:3.22 as base
     2	ENV APP_HOME /app
     3	ARG DB_PASSWORD=labpass
     4	WORKDIR $APP_HOME
     5	CMD echo "lint me"
```

```console runnable
$ docker build -t lint-demo . 2>&1 | tail -n 6; echo "exit ${PIPESTATUS[0]}"

 4 warnings found (use docker --debug to expand):
 - FromAsCasing: 'as' and 'FROM' keywords' casing do not match (line 1)
 - LegacyKeyValueFormat: "ENV key=value" should be used instead of legacy "ENV key value" format (line 2)
 - SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD") (line 3)
 - JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals (line 5)
exit 0
```

The build worked and exited **`0`**, and the end of its output listed the warnings:

- **`4 warnings found (use docker --debug to expand)`**: the count, and how to see more.
- **`FromAsCasing`**, **`LegacyKeyValueFormat`**, **`SecretsUsedInArgOrEnv`**, **`JSONArgsRecommended`**: the name of each rule that fired, then its message, then the line it points at, **`(line 1)`** to **`(line 5)`**.

With `--progress=plain`, the warnings also appear in the progress, under the step that loads the Dockerfile:

```console runnable
$ docker build --progress=plain --no-cache -t lint-demo . 2>&1 | grep WARN
#1 WARN: FromAsCasing: 'as' and 'FROM' keywords' casing do not match (line 1)
#1 WARN: LegacyKeyValueFormat: "ENV key=value" should be used instead of legacy "ENV key value" format (line 2)
#1 WARN: SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD") (line 3)
#1 WARN: JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals (line 5)
```

**`#1 WARN:`**: the checks belong to step **`#1`**, `load build definition from Dockerfile`. They ran while the Dockerfile was being read, before `FROM` or any other step.

A quiet build hides them completely:

```console runnable
$ docker build -q -t lint-demo .; echo "exit $?"
sha256:ff7574580f7454543e635220d432c82436ebd34ad944a781fdec949a82c59dd1
exit 0
```

Only the image ID, and **`exit 0`**. A pipeline that builds with `-q` never shows a warning. `--debug` goes the other way and expands each one:

```console runnable
$ docker --debug build -t lint-demo . 2>&1 | sed -n '/warnings found/,/^ - LegacyKeyValueFormat/p'
 4 warnings found:
 - SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD") (line 3)
Sensitive data should not be used in the ARG or ENV commands
More info: https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Dockerfile:3
--------------------
   1 |     FROM alpine:3.22 as base
   2 |     ENV APP_HOME /app
   3 | >>> ARG DB_PASSWORD=labpass
   4 |     WORKDIR $APP_HOME
   5 |     CMD echo "lint me"
--------------------

 - JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals (line 5)
JSON arguments recommended for ENTRYPOINT/CMD to prevent unintended behavior related to OS signals
More info: https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
Dockerfile:5
--------------------
   3 |     ARG DB_PASSWORD=labpass
   4 |     WORKDIR $APP_HOME
   5 | >>> CMD echo "lint me"
   6 |
--------------------

 - FromAsCasing: 'as' and 'FROM' keywords' casing do not match (line 1)
The 'as' keyword should match the case of the 'from' keyword
More info: https://docs.docker.com/go/dockerfile/rule/from-as-casing/
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as base
   2 |     ENV APP_HOME /app
   3 |     ARG DB_PASSWORD=labpass
--------------------

 - LegacyKeyValueFormat: "ENV key=value" should be used instead of legacy "ENV key value" format (line 2)
```

Each warning now has the rule's description (**`The 'as' keyword should match the case of the 'from' keyword`**), a **`More info:`** link to its page, and the lines of the Dockerfile around it, with **`>>>`** marking the line.

## Checking without building: --check

"To run build checks without actually building, you can use the `docker build` command as you typically would, but with the addition of the `--check` flag" (from the docs):

```console runnable
$ docker build --check .; echo "exit $?"
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 141B done
#1 DONE 0.0s

#2 [internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s
Check complete, 4 warnings have been found!

WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
'as' and 'FROM' keywords' casing do not match
Dockerfile:1
--------------------
   1 | >>> FROM alpine:3.22 as base
   2 |     ENV APP_HOME /app
   3 |     ARG DB_PASSWORD=labpass
--------------------

WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
"ENV key=value" should be used instead of legacy "ENV key value" format
Dockerfile:2
--------------------
   1 |     FROM alpine:3.22 as base
   2 | >>> ENV APP_HOME /app
   3 |     ARG DB_PASSWORD=labpass
   4 |     WORKDIR $APP_HOME
--------------------

WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD")
Dockerfile:3
--------------------
   1 |     FROM alpine:3.22 as base
   2 |     ENV APP_HOME /app
   3 | >>> ARG DB_PASSWORD=labpass
   4 |     WORKDIR $APP_HOME
   5 |     CMD echo "lint me"
--------------------

WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
Dockerfile:5
--------------------
   3 |     ARG DB_PASSWORD=labpass
   4 |     WORKDIR $APP_HOME
   5 | >>> CMD echo "lint me"
   6 |
--------------------
exit 1
```

- **`#1`** to **`#3`**: the only steps. BuildKit read the Dockerfile, the base image's configuration (**`load metadata for docker.io/library/alpine:3.22`**) and the `.dockerignore`. Some checks need those last two; none of the Dockerfile's steps ran.
- **`Check complete, 4 warnings have been found!`**: the result. Each **`WARNING:`** has the rule name, its link, the message and the lines around it, the same detail as `--debug`.
- **`exit 1`**: "Unlike a regular build, if any violations are reported when using the `--check` flag, the command exits with a non-zero status code" (from the docs). That makes `docker build --check .` a CI step on its own.

The report goes to standard output and the progress to standard error, and `-q` hides only the progress:

```console runnable
$ docker build -q --check . 2>/dev/null | grep '^WARNING'
WARNING: FromAsCasing - https://docs.docker.com/go/dockerfile/rule/from-as-casing/
WARNING: LegacyKeyValueFormat - https://docs.docker.com/go/dockerfile/rule/legacy-key-value-format/
WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
```

`--check` is "a convenient shorthand for `--call=check`" (from the docs), and `--call` takes a format. As JSON, each warning is an object:

```console runnable
$ docker build --call=check,format=json . 2>/dev/null | jq '.warnings[0]'
{
  "ruleName": "FromAsCasing",
  "description": "The 'as' keyword should match the case of the 'from' keyword",
  "url": "https://docs.docker.com/go/dockerfile/rule/from-as-casing/",
  "detail": "'as' and 'FROM' keywords' casing do not match",
  "location": {
    "ranges": [
      {
        "start": {
          "line": 1
        },
        "end": {
          "line": 1
        }
      }
    ]
  }
}
```

- **`ruleName`**, **`description`** and **`url`**: the rule.
- **`detail`**: the message for this Dockerfile.
- **`location.ranges`**: the lines, here **`1`** to **`1`**.

The document also has a `sources` list with the Dockerfile's content in base64. With `jq`, a pipeline can turn the warnings into one line each, or into annotations for a pull request:

```console runnable
$ docker build --call=check,format=json . 2>/dev/null | jq -r ".warnings[] | \"\(.location.ranges[0].start.line): \(.ruleName): \(.detail)\""; echo "exit ${PIPESTATUS[0]}"
1: FromAsCasing: 'as' and 'FROM' keywords' casing do not match
2: LegacyKeyValueFormat: "ENV key=value" should be used instead of legacy "ENV key value" format
3: SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "DB_PASSWORD")
5: JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
exit 1
```

The exit code is **`1`** in JSON too. `--call` has other methods, `targets` and `outline`, which *Inspecting and debugging builds* in [[buildkit-builds]] reads.

Because `--check` runs no step, a `RUN` that would fail does not fail it:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
FROM alpine:3.22
RUN echo "this step runs" && false
CMD ["true"]
Check complete, no warnings found.
exit 0
```

**`Check complete, no warnings found.`** and **`exit 0`**, although the `RUN` ends with `false`. Building it runs the step:

```console runnable
$ docker build -q . 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: process "/bin/sh -c echo \"this step runs\" && false" did not complete successfully: exit code: 1
```

A clean check means the Dockerfile follows the rules, not that it builds. The fixed version of the first Dockerfile:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
FROM alpine:3.22 AS base
ENV APP_HOME=/app
WORKDIR $APP_HOME
CMD ["echo", "lint me"]
Check complete, no warnings found.
exit 0
```

```console runnable
$ docker build -q -t lint-demo . >/dev/null && docker run --rm lint-demo
lint me
```

- **`AS`** in capitals, like `FROM`.
- **`ENV APP_HOME=/app`**, with `=`.
- No `DB_PASSWORD` build argument: a password belongs in a build secret, *Build secrets* in [[buildkit-builds]].
- **`CMD ["echo", "lint me"]`**, the exec form, so that `echo` runs as PID 1 and receives signals; *CMD vs ENTRYPOINT* explains why.

## Every rule

BuildKit v0.33 has 22 rules: 21 run by default and one, `InvalidDefinitionDescription`, is experimental. Each one has a page under `https://docs.docker.com/go/dockerfile/rule/`, except `InvalidBaseImagePlatform`. The Dockerfiles below trigger all of them.

### Stages and FROM

```console runnable
$ cat -n Dockerfile
     1	ARG BASE_TAG
     2	FROM alpine:${BASE_TAG} AS Build
     3	FROM alpine:3.22 as tools
     4	FROM busybox AS tools
     5	FROM busybox AS scratch
     6	FROM ${FLAVOUR}busybox:latest AS flavour
     7	FROM --platform=$TARGETPLATFORM alpine:3.22 AS native
     8	FROM --platform=linux/amd64 alpine:3.22 AS cross
     9	FROM --platform=linux/amd64 alpine:3.22 AS cross-amd64
```

Line 2 uses a build argument without a default, and the check stops there:

```console runnable
$ docker build --check . 2>&1 | sed -n '/^ERROR/,$p'; echo "exit ${PIPESTATUS[0]}"
ERROR: failed to parse stage name "alpine:": invalid reference format
Dockerfile:2
--------------------
   1 |     ARG BASE_TAG
   2 | >>> FROM alpine:${BASE_TAG} AS Build
   3 |     FROM alpine:3.22 as tools
   4 |     FROM busybox AS tools
--------------------

exit 1
```

**`ERROR: failed to parse stage name "alpine:": invalid reference format`**: with `BASE_TAG` empty, the image name is `alpine:`, which is not a name at all. That is an error, not a warning, and no rule ran. With a value for `BASE_TAG`, the list:

```console runnable
$ docker build --call=check,format=json --build-arg BASE_TAG=3.22 . 2>/dev/null | jq -r ".warnings[] | \"\(.location.ranges[0].start.line): \(.ruleName): \(.detail)\""
2: StageNameCasing: Stage name 'Build' should be lowercase
3: FromAsCasing: 'as' and 'FROM' keywords' casing do not match
4: DuplicateStageName: Duplicate stage name "tools", stage names should be unique
5: ReservedStageName: Stage name should not use the same name as reserved stage "scratch"
2: InvalidDefaultArgInFrom: Default value for ARG alpine:${BASE_TAG} results in empty or invalid base image name
6: UndefinedArgInFrom: FROM argument 'FLAVOUR' is not declared
7: RedundantTargetPlatform: Setting platform to predefined $TARGETPLATFORM in FROM is redundant as this is the default behavior
8: FromPlatformFlagConstDisallowed: FROM --platform flag should not use constant value "linux/amd64"
```

- **`2: StageNameCasing`**: `Build`. Stage names should be lowercase.
- **`3: FromAsCasing`**: `as` after `FROM`. Both keywords should have the same case.
- **`4: DuplicateStageName`**: a second stage called `tools`. A stage name exists to be referred to, by `--target` or `COPY --from`, and this one names two stages.
- **`5: ReservedStageName`**: the docs reserve two names, `context` and `scratch`; `FROM scratch` already means the empty image.
- **`2: InvalidDefaultArgInFrom`**: line 2 again. `--build-arg BASE_TAG=3.22` was given, but this rule ignores it on purpose (from the source, `dockerfile2llb/validations.go`):

```go
func validateBaseImagesWithDefaultArgs(stages []instructions.Stage, shlex *shell.Lex, env *llb.EnvList, argCmds []instructions.ArgCommand, lint *linter.Linter) {
	// Build the arguments as if no build options were given
	// and using only defaults.
	args, _, err := buildMetaArgs(env, shlex, argCmds, nil)
```

"An image build should not require `--build-arg` to be used to produce a valid build" (from the docs). The fix is a default, `ARG BASE_TAG=3.22`.
- **`6: UndefinedArgInFrom`**: `FLAVOUR` was never declared with `ARG`, so `${FLAVOUR}` is empty and the stage uses plain `busybox:latest`. "This check also tries to detect and warn when a `FROM` instruction reference miss-spelled built-in build arguments, like `BUILDPLATFORM`" (from the docs).
- **`7: RedundantTargetPlatform`**: `--platform=$TARGETPLATFORM` is what `FROM` does anyway.
- **`8: FromPlatformFlagConstDisallowed`**: a constant platform. That stage can only ever build for `linux/amd64`, whatever `--platform` the build gets. Line 9 is the same `FROM`, and nothing was reported, because its stage name says so (from the source, `dockerfile2llb/validations.go`):

```go
	}

	// Check if the platform os or architecture is used in the stage name
	// at all. If it is, then disable this warning.
	if strings.Contains(stageName, p.OS) || strings.Contains(stageName, p.Architecture) {
```

`cross-amd64` contains `amd64`, so the constant is taken as deliberate. *Platforms and image indexes* in [[multi-platform-and-cache]] builds for several platforms.

The list is not in line order: rules that only need the parsed Dockerfile come first, the ones evaluated while BuildKit converts each stage after.

### Instructions

```console runnable
$ cat -n Dockerfile
     1	FROM alpine:3.22
     2	MAINTAINER lab@example.com
     3	WORKDIR app
     4	ENV PATH=/opt/bin:$PAHT
     5	copy . .
     6	ENV MODE production
     7	ARG API_TOKEN
     8	ENV DB_PASSWORD_FILE=/run/secrets/db
     9	ARG GPG_PUBLIC_KEY
    10	EXPOSE 8080/TCP
    11	EXPOSE 127.0.0.1:80:80
    12	RUN echo one \
    13
    14	    && echo two
    15	ENTRYPOINT ["sh", "-c"]
    16	ENTRYPOINT ["ash", "-c"]
    17	CMD echo hello
```

```console runnable
$ docker build --call=check,format=json . 2>/dev/null | jq -r ".warnings[] | \"\(.location.ranges[0].start.line): \(.ruleName): \(.detail)\""
14: NoEmptyContinuation: Empty continuation line
2: MaintainerDeprecated: Maintainer instruction is deprecated in favor of using label
5: ConsistentInstructionCasing: Command 'copy' should match the case of the command majority (uppercase)
3: WorkdirRelativePath: Relative workdir "app" can have unexpected results if the base image changes
4: UndefinedVar: Usage of undefined variable '$PAHT' (did you mean $PATH?)
6: LegacyKeyValueFormat: "ENV key=value" should be used instead of legacy "ENV key value" format
7: SecretsUsedInArgOrEnv: Do not use ARG or ENV instructions for sensitive data (ARG "API_TOKEN")
10: ExposeProtoCasing: Defined protocol '8080/TCP' in EXPOSE instruction should be lowercase
11: ExposeInvalidFormat: EXPOSE instruction should not define an IP address or host-port mapping, found '127.0.0.1:80:80'
15: MultipleInstructionsDisallowed: Multiple ENTRYPOINT instructions should not be used in the same stage because only the last one will be used
17: JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
```

- **`14: NoEmptyContinuation`**: line 13 is empty, right after the `\` on line 12. Empty continuation lines "will generate errors in future versions of the Dockerfile syntax" (from the docs); a comment line there is allowed.
- **`2: MaintainerDeprecated`**: use a label, `LABEL org.opencontainers.image.authors="lab@example.com"`.
- **`5: ConsistentInstructionCasing`**: `copy` in a Dockerfile whose other instructions are in capitals. Instructions work in either case, but one file should use one.
- **`3: WorkdirRelativePath`**: `WORKDIR app` with no absolute `WORKDIR` before it, so the folder depends on the base image's working directory, which can change.
- **`4: UndefinedVar`**: **`'$PAHT' (did you mean $PATH?)`**, with a suggestion. The rule only looks at what BuildKit expands itself: it "does not evaluate undefined variables for `RUN`, `CMD`, and `ENTRYPOINT` instructions where you use the shell form" (from the docs), since the shell resolves those when the container runs.
- **`6: LegacyKeyValueFormat`**: `ENV MODE production`, the old form without `=`.
- **`7: SecretsUsedInArgOrEnv`**: `API_TOKEN`. Lines 8 and 9, **`DB_PASSWORD_FILE`** and **`GPG_PUBLIC_KEY`**, were not reported. The rule matches names, not values (from the source, `dockerfile2llb/validations.go`):

```go
func getSecretsRegex() (*regexp.Regexp, *regexp.Regexp) {
	// Check for either full value or first/last word.
	// Examples: api_key, DATABASE_PASSWORD, GITHUB_TOKEN, secret_MESSAGE, AUTH
	// Case insensitive.
	secretsRegexpOnce.Do(func() {
		secretTokens := []string{
			"apikey",
			"auth",
			"credential",
			"credentials",
			"key",
			"password",
			"pword",
			"passwd",
			"secret",
			"token",
		}
		pattern := `(?i)(?:_|^)(?:` + strings.Join(secretTokens, "|") + `)(?:_|$)`
		secretsRegexp = regexp.MustCompile(pattern)

		allowTokens := []string{
			"public",
			"file",
			"version",
		}
		allowPattern := `(?i)(?:_|^)(?:` + strings.Join(allowTokens, "|") + `)(?:_|$)`
		secretsAllowRegexp = regexp.MustCompile(allowPattern)
	})
	return secretsRegexp, secretsAllowRegexp
```

A name warns when one of its `_`-separated words is `apikey`, `auth`, `credential`, `credentials`, `key`, `password`, `pword`, `passwd`, `secret` or `token`, unless another word is `public`, `file` or `version`. `DB_PASSWORD_FILE` holds a path to a secret, and `GPG_PUBLIC_KEY` a public key. A secret under a name like `DB_PASS` passes the rule and is still in the image.
- **`10: ExposeProtoCasing`**: `8080/TCP`; write `8080/tcp`.
- **`11: ExposeInvalidFormat`**: `EXPOSE` documents a container port. An address or a host port belongs to `docker run -p`; the rule says this "will become an error in a future release".
- **`15: MultipleInstructionsDisallowed`**: two `ENTRYPOINT`s, and the warning points at the **first**, line 15 (from the source, `dockerfile2llb/validations.go`):

```go
func validateUsedOnce(c instructions.Command, loc *instructionTracker, lint *linter.Linter) {
	if loc.IsSet {
		msg := linter.RuleMultipleInstructionsDisallowed.Format(c.Name())
		// Report the location of the previous invocation because it is the one
		// that will be ignored.
		lint.Run(&linter.RuleMultipleInstructionsDisallowed, loc.Loc, msg)
	}
	loc.MarkUsed(c.Location())
}
```

Only the last `CMD`, `ENTRYPOINT` or `HEALTHCHECK` of a stage counts, so the first one is the line doing nothing.
- **`17: JSONArgsRecommended`**: `CMD echo hello`, the shell form.

Two cases that look like mistakes and pass:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
FROM alpine:3.22
SHELL ["/bin/ash", "-c"]
WORKDIR /srv
WORKDIR app
CMD echo hello
Check complete, no warnings found.
exit 0
```

- **`CMD echo hello`** passed, because the Dockerfile has a `SHELL` instruction (from the source, `dockerfile2llb/convert.go`):

```go
func dispatchCmd(d *dispatchState, c *instructions.CmdCommand, lint *linter.Linter) error {
	validateUsedOnce(c, &d.cmd, lint)

	args := c.CmdLine
	if c.PrependShell {
		if len(d.image.Config.Shell) == 0 {
			msg := linter.RuleJSONArgsRecommended.Format(c.Name())
			lint.Run(&linter.RuleJSONArgsRecommended, c.Location(), msg)
		}
		args = withShell(d.image, args)
```

The rule only fires when the image has no shell set. Setting it "indicates that using shell form is a conscious decision" (from the docs).
- **`WORKDIR app`** passed, because `WORKDIR /srv` came first in the same Dockerfile.

### A file the context does not have

```console runnable
$ cat .dockerignore Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
secret.txt
FROM alpine:3.22
COPY secret.txt /
Check complete, 1 warning has been found!

WARNING: CopyIgnoredFile - https://docs.docker.com/go/dockerfile/rule/copy-ignored-file/
Attempting to Copy file "secret.txt" that is excluded by .dockerignore
Dockerfile:2
--------------------
   1 |     FROM alpine:3.22
   2 | >>> COPY secret.txt /
   3 |
--------------------
exit 1
```

**`CopyIgnoredFile`**: `secret.txt` matches the `.dockerignore`, so the builder never receives it. The check warns; the build fails:

```console runnable
$ docker build -q . 2>&1 | tail -n 1
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref lkbcaf8myp7a0fbygjixvz7oq::xkld2n40e1od76l9x6ra8quk7: "/secret.txt": not found
```

**`"/secret.txt": not found`**: the file is in the folder but not in the context. *Build context and .dockerignore* explains why.

### A base image for another platform

`InvalidBaseImagePlatform` needs an image built for another platform. This node is `linux/arm64`; an image built for `linux/amd64` only, from `scratch` so that nothing has to run:

```console runnable
$ docker build -q --platform linux/amd64 --provenance=false -t amd64-only . >/dev/null; docker image ls --tree amd64-only
IMAGE                ID             DISK USAGE   CONTENT SIZE   EXTRA
amd64-only:latest    de0484d4ca75       1.03kB         1.03kB
└─ linux/amd64       de0484d4ca75       1.03kB         1.03kB
```

**`└─ linux/amd64`**: one platform. A Dockerfile that uses it:

```console runnable
$ docker build --check . 2>/dev/null; echo "exit $?"
Check complete, 1 warning has been found!

WARNING: InvalidBaseImagePlatform
Base image amd64-only was pulled with platform "linux/amd64", expected "linux/arm64" for current build
Dockerfile:1
--------------------
   1 | >>> FROM amd64-only
   2 |     COPY Dockerfile /
   3 |
--------------------
exit 1
```

**`WARNING: InvalidBaseImagePlatform`** has no link, because the rule has no page (from the source, `linter/ruleset.go`):

```go
	RuleInvalidBaseImagePlatform = LinterRule[func(string, string, string) string]{
		Name:        "InvalidBaseImagePlatform",
		Description: "Base image platform does not match expected target platform",
		Format: func(image, expected, actual string) string {
			return fmt.Sprintf("Base image %s was pulled with platform %q, expected %q for current build", image, actual, expected)
		},
	}
```

There is no `URL` field. The message says what happened: **`pulled with platform "linux/amd64", expected "linux/arm64"`**. A real build goes through:

```console runnable
$ docker build -t on-amd . 2>&1 | tail -n 2; docker image inspect -f '{{.Architecture}}' on-amd
 1 warning found (use docker --debug to expand):
 - InvalidBaseImagePlatform: Base image amd64-only was pulled with platform "linux/amd64", expected "linux/arm64" for current build (line 1)
amd64
```

The build passed with the warning, and **`amd64`** is the image's architecture: an image this machine can only run with emulation. The docs' own example of `--check` on the Docker documentation's repository reports this rule.

### Only the target counts

"`check`: Evaluate build checks for the either the entire Dockerfile or the selected target, without executing a build" (from the docs):

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null | grep '^WARNING'; docker build --check --target clean . 2>/dev/null
FROM alpine:3.22 AS loose
CMD echo loose
FROM alpine:3.22 AS clean
CMD ["echo", "clean"]
WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
Check complete, no warnings found.
```

The whole Dockerfile has one warning, for `CMD echo loose` in the stage `loose`. With **`--target clean`**, the check ignores the stage the target does not use: **`no warnings found`**.

### Errors are not checks

A Dockerfile BuildKit cannot read fails before any rule:

```console runnable
$ docker build --check . 2>&1 | grep ERROR; echo "exit ${PIPESTATUS[0]}"
ERROR: dockerfile parse error on line 3: unknown instruction: COPYY (did you mean COPY?)
exit 1
```

**`dockerfile parse error on line 3: unknown instruction: COPYY (did you mean COPY?)`**, exit **`1`**, with or without `--check`.

## Configuring the checks

The `check` parser directive, on the first lines of the Dockerfile, applies to everyone who builds it. `error=true` turns warnings into a failure:

```console runnable
$ cat Dockerfile; docker build --progress=plain --no-cache -t strict . > build.log 2>&1; echo "exit $?"; grep -c 'step ran' build.log; tail -n 3 build.log
# check=error=true
FROM alpine:3.22
RUN echo step ran
CMD echo "Hello, world!"
exit 1
0
 1 warning found (use docker --debug to expand):
 - JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals (line 4)
ERROR: failed to build: failed to solve: lint violation found for rules: JSONArgsRecommended
```

- **`exit 1`**: the build failed.
- **`0`**: `step ran` is not in the log; the `RUN` never started. "This will cause the build to error out when after the build checks are run, before the actual build gets executed" (from the docs).
- **`ERROR: failed to build: failed to solve: lint violation found for rules: JSONArgsRecommended`**: the rules that failed it.

The same setting can come from the command line, as the build argument `BUILDKIT_DOCKERFILE_CHECK`, without touching the Dockerfile:

```console runnable
$ docker build -q --build-arg BUILDKIT_DOCKERFILE_CHECK=error=true -t strict . 2>&1 | tail -n 1; echo "exit ${PIPESTATUS[0]}"
ERROR: failed to build: failed to solve: lint violation found for rules: JSONArgsRecommended
exit 1
```

### Where the directive must be

A directive is only read at the very top. "Once a comment, empty line or builder instruction has been processed, BuildKit no longer looks for parser directives. Instead it treats anything formatted as a parser directive as a comment" (from the docs). An empty line first:

```console runnable
$ cat -n Dockerfile; docker build -q -t strict .; echo "exit $?"
     1
     2	# check=error=true
     3	FROM alpine:3.22
     4	CMD echo "Hello, world!"
sha256:25b961454e859edef363fe52a1dbe0d9755a7d44b48eb0a91f227370bd78bcd3
exit 0
```

A comment first:

```console runnable
$ cat -n Dockerfile; docker build -q -t strict .; echo "exit $?"
     1	# Lab image
     2	# check=error=true
     3	FROM alpine:3.22
     4	CMD echo "Hello, world!"
sha256:63524b5e7df8a5f331e0e7794ab3aeca22d8a424ba7457a9edc3e9c96a6a339d
exit 0
```

Both built, exit **`0`**: `# check=error=true` was an ordinary comment. Nothing warns about a directive that is ignored. `# syntax=` and `# check=` can follow each other, since both are directives.

### Skipping and experimental rules

`skip=` takes a comma-separated list of rules. The docs' example:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
# check=skip=JSONArgsRecommended,StageNameCasing
FROM alpine:3.22 AS BASE_STAGE
CMD echo "Hello, world!"
Check complete, no warnings found.
exit 0
```

The stage name `BASE_STAGE` and the shell-form `CMD` would both warn; **`no warnings found`**. `skip=all` turns every rule off:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
# check=skip=all
FROM alpine:3.22 AS BASE_STAGE
CMD echo "Hello, world!"
# version of the app
ARG VERSION=1
Check complete, no warnings found.
exit 0
```

The comment `# version of the app` before `ARG VERSION` breaks the experimental rule `InvalidDefinitionDescription`, which is off by default. `experimental=` turns it on, even with `skip=all`: "the `experimental` directive takes precedence over the `skip` directive" (from the docs):

```console runnable
$ head -n 1 Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
# check=skip=all;experimental=all
Check complete, 1 warning has been found!

WARNING: InvalidDefinitionDescription - https://docs.docker.com/go/dockerfile/rule/invalid-definition-description/
Comment for ARG should follow the format: `# VERSION <description>`
Dockerfile:5
--------------------
   3 |     CMD echo "Hello, world!"
   4 |     # version of the app
   5 | >>> ARG VERSION=1
   6 |
--------------------
exit 1
```

The rule wants a comment before an `ARG` or a `FROM` to start with the argument or stage name, because that comment becomes its description in `--call=outline` and `--call=targets`. One experimental rule can be enabled by name, here from the command line:

```console runnable
$ docker build --check --build-arg BUILDKIT_DOCKERFILE_CHECK=experimental=InvalidDefinitionDescription . 2>/dev/null | sed -n 3,4p
WARNING: InvalidDefinitionDescription - https://docs.docker.com/go/dockerfile/rule/invalid-definition-description/
Comment for ARG should follow the format: `# VERSION <description>`
```

A comment in the expected form passes every rule, experimental ones included:

```console runnable
$ cat Dockerfile; docker build --check --build-arg BUILDKIT_DOCKERFILE_CHECK=experimental=all . 2>/dev/null
FROM alpine:3.22
# VERSION is the version of the app
ARG VERSION=1
Check complete, no warnings found.
```

### The build argument replaces the directive

The two settings are not merged. A Dockerfile that skips `JSONArgsRecommended`:

```console runnable
$ cat Dockerfile; docker build --check . 2>/dev/null; echo "exit $?"
# check=skip=JSONArgsRecommended
FROM alpine:3.22
CMD echo hi
Check complete, no warnings found.
exit 0
```

The same check, with `BUILDKIT_DOCKERFILE_CHECK=error=true` on the command line:

```console runnable
$ docker build --check --build-arg BUILDKIT_DOCKERFILE_CHECK=error=true . 2>/dev/null | sed -n 1,4p
Check complete, 1 warning has been found!

WARNING: JSONArgsRecommended - https://docs.docker.com/go/dockerfile/rule/json-args-recommended/
JSON arguments recommended for CMD to prevent unintended behavior related to OS signals
```

The skipped rule is back. When the build argument is set, BuildKit does not read the directive at all (from the source, `dockerfile2llb/convert.go`):

```go
func newRuleLinter(dt []byte, opt *ConvertOpt) (*linter.Linter, error) {
	var lintConfig *linter.Config
	if opt.Client != nil && opt.Client.LinterConfig != nil {
		lintConfig = opt.Client.LinterConfig
	} else {
		var err error
		lintOptionStr, _, _, _ := parser.ParseDirective("check", dt)
		lintConfig, err = linter.ParseLintOptions(lintOptionStr)
		if err != nil {
			return nil, errors.Wrapf(err, "failed to parse check options")
		}
	}
	lintConfig.Warn = opt.Warn
	return linter.New(lintConfig), nil
}
```

To fail a CI build while keeping a skip, pass both: `--build-arg "BUILDKIT_DOCKERFILE_CHECK=skip=JSONArgsRecommended;error=true"`.

| Setting | Effect |
| --- | --- |
| `# check=skip=A,B` | turn off the rules `A` and `B` |
| `# check=skip=all` | turn off every rule |
| `# check=error=true` | fail the build when a rule fires, before any step |
| `# check=experimental=all` or `=A` | turn on experimental rules, even with `skip=all` |
| `skip=…;error=true` | several settings, separated by `;` |
| `--build-arg BUILDKIT_DOCKERFILE_CHECK=…` | the same settings from the command line, replacing the directive |

"When using the `check` directive, with `error=true` option, it is recommended to pin the Dockerfile syntax to a specific version. Otherwise, your build may start to fail when new checks are added in the future versions" (from the docs). The `# syntax=` directive is in *Your first Dockerfile*; with no such line, as here, the checks are the ones of the builder's own BuildKit, so updating Docker can add rules. *Load, hand over, pin and check in a workflow* in [[ci-cd]] runs the checks in GitHub Actions.

```quiz
id: check-exit
question: How do you make a CI pipeline fail when a Dockerfile has check warnings, without building it?
options:
  - "`docker build --quiet .`"
  - text: "`docker build --check .`, which exits with 1 when a rule fires"
    correct: true
  - "`docker build --lint=strict .`"
  - Warnings can never fail a pipeline
explain: "`--check` evaluates the rules without running a step and exits with 1 on any warning. `# check=error=true` does the same for real builds. `-q` hides warnings completely."
```

```quiz
id: directive-place
question: "A Dockerfile starts with `# Build the API`, then `# check=error=true`, then `FROM`. Its `CMD` uses the shell form. What does `docker build .` do?"
options:
  - Fails before running any step
  - text: Builds and exits with 0, printing a warning
    correct: true
  - Fails after the last step
  - Refuses the Dockerfile because of the unknown directive
explain: Directives are read only before the first comment, empty line or instruction. After `# Build the API`, `# check=error=true` is an ordinary comment.
```

```command
id: check-cmd
question: Run the build checks for the Dockerfile in the current folder, without building an image.
accept:
  - docker build --check .
  - docker buildx build --check .
  - docker build --call=check .
  - docker buildx build --call=check .
pattern: '^docker (buildx )?build (--check|--call[ =]check) \.$'
```

## Heredocs

A long `RUN` is usually a chain of commands joined by `&& \`. "Here-documents allow redirection of subsequent Dockerfile lines to the input of `RUN` or `COPY` commands. If such command contains a here-document the Dockerfile considers the next lines until the line only containing a here-doc delimiter as part of the same command" (from the docs). `ADD` takes them too, and so does an `ONBUILD` holding one of the three (from the source, `parser/parser.go`):

```go
var (
	// Directives allowed to contain heredocs
	heredocDirectives = map[string]bool{
		command.Add:  true,
		command.Copy: true,
		command.Run:  true,
	}

	// Directives allowed to contain directives containing heredocs
	heredocCompoundDirectives = map[string]bool{
		command.Onbuild: true,
	}
```

### In RUN

Eight `RUN` heredocs, each writing a file:

```console runnable
$ cat -n Dockerfile
     1	FROM alpine:3.22
     2	ARG WHO=build
     3	RUN <<EOF
     4	echo "plain: who=$WHO, shell $0, pid $$" > /plain.txt
     5	EOF
     6	RUN <<"EOF"
     7	echo "quoted: who=$WHO" > /quoted.txt
     8	EOF
     9	RUN <<EOF cat > /cat-plain.txt
    10	who=$WHO
    11	EOF
    12	RUN <<"EOF" cat > /cat-quoted.txt
    13	who=$WHO
    14	EOF
    15	RUN <<EOF
    16	#!/bin/sh
    17	echo "script: $0" > /shebang.txt
    18	ls -l /dev/pipes >> /shebang.txt
    19	EOF
    20	RUN <<EOF
    21	#!/usr/bin/awk -f
    22	BEGIN { print "awk says who=" ENVIRON["WHO"] > "/awk.txt" }
    23	EOF
    24	RUN <<FILE1 cat > /file1 && <<FILE2 cat > /file2
    25	I am
    26	first
    27	FILE1
    28	I am
    29	second
    30	FILE2
    31	RUN <<EOF
    32	false
    33	echo "still ran after false" > /no-set-e.txt
    34	EOF
    35	CMD ["sh", "-c", "head /*.txt /file1 /file2"]
```

```console runnable
$ docker build --progress=plain -t hd . 2>&1 | grep -E '^#[0-9]+ \[' | awk '!seen[$1]++' | cut -c1-90
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [internal] preparing inline document
#5 [internal] preparing inline document
#6 [1/9] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a
#7 [2/9] RUN <<EOF (echo "plain: who=build, shell $0, pid $$" > /plain.txt)
#8 [3/9] RUN <<"EOF" (echo "quoted: who=build" > /quoted.txt)
#9 [4/9] RUN <<EOF cat > /cat-plain.txt
#10 [5/9] RUN <<"EOF" cat > /cat-quoted.txt
#11 [6/9] RUN <<EOF (#!/bin/sh...)
#12 [7/9] RUN <<EOF (#!/usr/bin/awk -f...)
#13 [8/9] RUN <<FILE1 cat > /file1 && <<FILE2 cat > /file2
#14 [9/9] RUN <<EOF (false...)
```

Each `<<WORD … WORD` block is one instruction and one step: **`[2/9]`** to **`[9/9]`**, eight steps for eight `RUN`s. **`#4`** and **`#5 [internal] preparing inline document`** are two extra steps, which the two scripts starting with `#!` needed. The image prints its files:

```console runnable
$ docker run --rm hd
==> /awk.txt <==
awk says who=build

==> /cat-plain.txt <==
who=build

==> /cat-quoted.txt <==
who=$WHO

==> /no-set-e.txt <==
still ran after false

==> /plain.txt <==
plain: who=build, shell /bin/sh, pid 1

==> /quoted.txt <==
quoted: who=build

==> /shebang.txt <==
script: /dev/pipes/EOF
total 4
-rwxr-xr-x    1 root     root            76 Oct  5 15:44 EOF

==> /file1 <==
I am
first

==> /file2 <==
I am
second
```

BuildKit handles a `RUN` heredoc in three ways (from the source, `dockerfile2llb/convert.go`):

```go

		if heredoc := parser.MustParseHeredoc(args[0]); heredoc != nil {
			data := c.Files[0].Data
			if c.Files[0].Chomp {
				data = parser.ChompHeredocContent(data)
			}

			if d.image.OS != "windows" && strings.HasPrefix(data, "#!") {
				// This is a single heredoc with a shebang, so create a file
				// and run it.
				// NOTE: choosing to expand doesn't really make sense here, so
				// we silently ignore that option if it was provided.
				sourcePath := "/"
				destPath := "/dev/pipes/"

				f := c.Files[0].Name
				st := llb.Scratch().Dir(sourcePath).File(
					llb.Mkfile(f, 0755, []byte(data)),
					dockerui.WithInternalName("preparing inline document"),
					llb.Platform(*d.platform),
				)

				mount := llb.AddMount(destPath, st, llb.SourcePath(sourcePath), llb.Readonly)
				opt = append(opt, mount)

				args = []string{path.Join(destPath, f)}
			} else {
				// Just a simple heredoc, so just run the contents in the
				// shell: this creates the effect of a "fake"-heredoc, so that
				// the syntax can still be used for shells that don't support
				// heredocs directly.
				// NOTE: like above, we ignore the expand option.
				args = []string{data}
```

1. **Only a heredoc, no `#!`** (lines 3, 6 and 31 of the Dockerfile): `args = []string{data}`, the whole text becomes the command of the default shell. "If the command only contains a here-document, its contents is evaluated with the default shell" (from the docs). **`plain: who=build, shell /bin/sh, pid 1`**: `$0` is `/bin/sh` and the script is PID 1 of the step's container.
2. **A heredoc whose first line is `#!`** (lines 15 and 20): BuildKit writes the text to a file with mode `0755`, mounts it under `/dev/pipes/` and runs it. **`script: /dev/pipes/EOF`**, and the listing shows **`-rwxr-xr-x … EOF`**, a file named after the delimiter. The mount exists only during the step. Any interpreter works: **`awk says who=build`** came from `#!/usr/bin/awk -f`.
3. **A heredoc with a command after it** (lines 9, 12 and 24): BuildKit puts the lines back together, the command line as written (`<<EOF cat > /cat-plain.txt`), the text and `EOF`, and hands the result to the shell, which reads the heredoc the way it always does.

The step names summarize the heredoc: **`RUN <<EOF (echo "plain: who=build, shell $0, pid $$" > /plain.txt)`** shows the first line, and **`(#!/bin/sh...)`** adds `...` when there are more. The summary shows `$WHO` already replaced by `build`, the value of the build argument; `$0` and `$$` stay as they are, because only the shell knows them.

#### Quoting the delimiter

In a shell, `<<"EOF"`, with the word in quotes, stops `$` from being expanded inside. In the first form it changes nothing: **`quoted: who=build`**. The comment in the code above says it, "we ignore the expand option": the text goes to `/bin/sh -c` as it is, and the shell expands `$WHO` because a build argument is an environment variable of every `RUN`. In the third form the shell reads the heredoc itself, so the quotes work: **`who=build`** in `/cat-plain.txt` and **`who=$WHO`** in `/cat-quoted.txt`.

#### Two heredocs in one RUN

Line 24 is the docs' example: `<<FILE1 cat > /file1 && <<FILE2 cat > /file2`. The first block, up to `FILE1`, went to the first `cat`, and the second, up to `FILE2`, to the second: **`I am`** **`first`** and **`I am`** **`second`**.

#### set -e

**`still ran after false`**: line 32's `false` failed, and the script went on, because a script stops at a failing command only with `set -e`. The step's exit code is the last command's, `0`. A chain of `&&` stops at the first failure; a heredoc needs `set -e` for the same effect:

```console runnable
$ cat Dockerfile; docker build -q . 2>&1 | tail -n 1
FROM alpine:3.22
RUN <<EOF
set -e
false
echo never
EOF
ERROR: failed to build: failed to solve: process "/bin/sh -c set -e\nfalse\necho never\n" did not complete successfully: exit code: 1
```

**`process "/bin/sh -c set -e\nfalse\necho never\n" did not complete successfully: exit code: 1`**: the error shows exactly what ran, `/bin/sh -c` with the whole heredoc as one argument, newlines as `\n`. `echo never` did not run. The docs' examples use `set -ex`, where `-x` also prints each command before running it.

### In COPY and ADD

"With `COPY` instructions, you can replace the source parameter with a here-doc indicator to write the contents of the here-document directly to a file" (from the docs):

```console runnable
$ cat -n Dockerfile
     1	FROM alpine:3.22
     2	ENV NAME=docker
     3	COPY <<EOF /out/plain.conf
     4	name=$NAME
     5	missing=[$NOPE]
     6	default=${NOPE:-fallback}
     7	escaped=\$NAME
     8	EOF
     9	COPY <<"EOF" /out/quoted.conf
    10	name=$NAME
    11	EOF
    12	COPY <<-EOF /out/chomp.txt
    13		tab-indented
    14	    space-indented
    15	EOF
    16	COPY <<EOF /out/notchomp.txt
    17		tab-indented
    18	EOF
    19	COPY <<one.txt <<two.txt /out/many/
    20	first
    21	one.txt
    22	second
    23	two.txt
    24	COPY <<EOF /out/dir/
    25	named after the delimiter
    26	EOF
    27	COPY --chmod=755 <<EOF /out/run.sh
    28	echo run
    29	EOF
    30	ADD <<EOF /out/added.txt
    31	added
    32	EOF
```

```console runnable
$ docker build --progress=plain -t hd2 . 2>&1 | grep -E '^#[0-9]+ \[' | awk '!seen[$1]++' | cut -c1-90
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [internal] preparing inline document
#5 [internal] preparing inline document
#6 [1/9] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a
#7 [internal] preparing inline document
#8 [internal] preparing inline document
#9 [internal] preparing inline document
#10 [internal] preparing inline document
#11 [internal] preparing inline document
#12 [internal] preparing inline document
#13 [internal] preparing inline document
#14 [2/9] COPY <<EOF /out/plain.conf
#15 [3/9] COPY <<EOF /out/quoted.conf
#16 [4/9] COPY <<-EOF /out/chomp.txt
#17 [5/9] COPY <<EOF /out/notchomp.txt
#18 [6/9] COPY <<one.txt <<two.txt /out/many/
#19 [7/9] COPY <<EOF /out/dir/
#20 [8/9] COPY --chmod=755 <<EOF /out/run.sh
#21 [9/9] ADD <<EOF /out/added.txt
```

Nine **`preparing inline document`** steps: one per heredoc, and `COPY <<one.txt <<two.txt` on line 19 has two. Each one writes the text to a file that the `COPY` then copies, so a heredoc file needs nothing from the build context. **`#15 [3/9] COPY <<EOF /out/quoted.conf`** shows the delimiter without its quotes. The result:

```console runnable
$ docker run --rm -w /out hd2 sh -c 'find . -mindepth 1 | sort | xargs stat -c "%A %3s %n"; head *.conf *.txt; cat -A chomp.txt notchomp.txt'
-rw-r--r--   6 ./added.txt
-rw-r--r--  32 ./chomp.txt
drwxr-xr-x 4096 ./dir
-rw-r--r--  26 ./dir/EOF
drwxr-xr-x 4096 ./many
-rw-r--r--   6 ./many/one.txt
-rw-r--r--   7 ./many/two.txt
-rw-r--r--  14 ./notchomp.txt
-rw-r--r--  54 ./plain.conf
-rw-r--r--  11 ./quoted.conf
-rwxr-xr-x   9 ./run.sh
==> plain.conf <==
name=docker
missing=[]
default=fallback
escaped=$NAME

==> quoted.conf <==
name=$NAME

==> added.txt <==
added

==> chomp.txt <==
tab-indented
    space-indented

==> notchomp.txt <==
	tab-indented
tab-indented$
    space-indented$
^Itab-indented$
```

The modes and sizes, then the contents:

- **`-rw-r--r--`**: a heredoc file has mode `644`. **`-rwxr-xr-x`** for **`./run.sh`**: `--chmod=755` worked as for any `COPY`.
- **`./dir/EOF`**: with a folder as the destination, the file is named after the delimiter. **`./many/one.txt`** and **`./many/two.txt`**: two heredocs in one `COPY`, two files, so a delimiter that is also a file name is useful.
- **`added.txt`**: `ADD` behaves like `COPY` here.

`plain.conf` was expanded when the image was built. "Regular here-doc variable expansion and tab stripping rules apply" (from the docs):

- **`name=docker`**: `$NAME`, from the `ENV`.
- **`missing=[]`**: an undefined variable becomes nothing.
- **`default=fallback`**: `${NOPE:-fallback}`, the same forms as elsewhere in a Dockerfile.
- **`escaped=$NAME`**: `\$` keeps a dollar sign.

**`name=$NAME`** in `quoted.conf`: for `COPY`, quotes around the delimiter do turn expansion off.

`<<-EOF` removes leading tabs (from the source, `parser/parser.go`):

```go
// ChompHeredocContent chomps leading tabs from the heredoc.
func ChompHeredocContent(src string) string {
	return reLeadingTabs.ReplaceAllString(src, "")
}
```

`reLeadingTabs` is `` (?m)^\t+ ``: tabs at the start of each line, nothing else. `cat -A` shows a tab as `^I` and each line end as `$`. In **`chomp.txt`**, **`tab-indented$`** lost its tab, and **`    space-indented$`** kept its four spaces. In **`notchomp.txt`**, written with `<<EOF`, the tab stayed: **`^Itab-indented$`**. Many editors turn tabs into spaces, and then `<<-` removes nothing.

### The docs' script example

The reference creates a script with `COPY <<-EOT` and runs it:

```console runnable
$ cat Dockerfile; docker build -t heredoc . 2>&1 | tail -n 2; docker run --rm heredoc
FROM alpine:3.22
ARG FOO=bar
COPY <<-EOT /script.sh
  echo "hello ${FOO}"
EOT
ENTRYPOINT ash /script.sh
 1 warning found (use docker --debug to expand):
 - JSONArgsRecommended: JSON arguments recommended for ENTRYPOINT to prevent unintended behavior related to OS signals (line 6)
hello bar
```

- **`hello bar`**: `${FOO}` was replaced by `bar` while building, so the script holds `echo "hello bar"`.
- **`JSONArgsRecommended`**: the docs' own `ENTRYPOINT ash /script.sh` is in shell form, and the build checks flag it.
- The text in the docs' example is indented with spaces, which `<<-` leaves: the script's line starts with two spaces, which `ash` ignores.

With the delimiter quoted, "the variable would not be expanded at build-time" (from the docs):

```console runnable
$ sed -n 3p Dockerfile; docker build -q -t heredoc . >/dev/null; docker run --rm heredoc; docker run --rm -e FOO=world heredoc
COPY <<-"EOT" /script.sh
hello
hello world
```

- **`hello `**: the script holds `echo "hello ${FOO}"`, and when the container runs, `FOO` does not exist. A build argument is not kept in the image.
- **`hello world`**: with `-e FOO=world`, the script finds it. "Note that `ARG FOO=bar` is excessive here, and can be removed" (from the docs).

So, for files: an unquoted delimiter fills in values when the image is built, and a quoted one leaves `$` for whoever reads the file later. For a `RUN` with only a heredoc, the shell expands everything either way.

```quiz
id: heredoc-quote
question: "With `ENV NAME=docker`, what does `COPY <<\"EOF\" /f.txt` followed by `hello $NAME` and `EOF` write?"
options:
  - "`hello docker`"
  - text: "`hello $NAME`"
    correct: true
  - "`hello `"
  - The build fails
explain: For COPY, a quoted delimiter turns expansion off and the text is written as it is.
```

```quiz
id: run-heredoc-quote
question: "With `ARG WHO=build`, a `RUN <<\"EOF\"` heredoc runs `echo \"who=$WHO\" > /w.txt`. What is in `/w.txt`?"
options:
  - "`who=$WHO`, because the delimiter is quoted"
  - text: "`who=build`"
    correct: true
  - "`who=`"
  - The build fails
explain: "A RUN made only of a heredoc passes its text to `/bin/sh -c` and ignores the quotes. The shell expands `$WHO`, which every RUN has as an environment variable."
```

## Cleaning up

The images and the build cache were removed:

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}}'
nginx:alpine
alpine:3.22
busybox:latest
```

```mistakes
- **Building with `-q` in CI.** A quiet build prints no warning at all. Run `docker build --check .` as its own step.
- **Putting `# check=` after a comment or an empty line.** It becomes an ordinary comment, with no warning. Directives go on the very first lines.
- **Combining the directive with `BUILDKIT_DOCKERFILE_CHECK`.** The build argument replaces the directive; repeat the skips in it.
- **Reading a clean `--check` as a working build.** No step runs during a check.
- **Skipping every rule to silence one.** Skip the one rule, or fix the line.
- **Hiding a secret behind a name the rule does not match.** `SecretsUsedInArgOrEnv` reads names only; a value in `ARG` or `ENV` stays in the image whatever it is called. Use a build secret.
- **Forgetting `set -e` in a `RUN` heredoc.** A failing command in the middle is ignored, and the step succeeds.
- **Quoting a `RUN <<"EOF"` delimiter to keep `$` as it is.** A heredoc-only `RUN` goes to the shell either way; quote inside the script, or use the heredoc with a command such as `cat`.
- **Indenting a `<<-` heredoc with spaces.** Only tabs are removed.
```

## Practice

```exercise
id: lint-fix
title: Make the checks pass
prompt: |
  This Dockerfile works but triggers three build checks. Fix it until `docker build --check .` reports nothing, **keeping its behaviour**: the stage is still named `base`, the working directory is still `/app`, and the container still prints `lint me`.
file: /home/learner/lab/m04/lint/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22 as base
  ENV APP_HOME /app
  WORKDIR $APP_HOME
  CMD echo "lint me"
lint:
  - name: CMD in exec form
    match: '^CMD \['
  - name: ENV uses KEY=value
    match: '^ENV APP_HOME=/app'
checks:
  - name: docker build --check passes
    run: cd /home/learner/lab/m04/lint && docker build --check . >/dev/null 2>&1 && echo clean
    expect: clean
  - name: The behaviour is unchanged
    run: cd /home/learner/lab/m04/lint && docker build -q -t lint-check . >/dev/null && echo "$(docker image inspect -f '{{.Config.WorkingDir}}' lint-check) $(docker run --rm lint-check)"
    expect: /app lint me
  - name: The stage is still named base
    run: grep -ciE '^FROM alpine:3\.22 AS base$' /home/learner/lab/m04/lint/Dockerfile
    expect: "1"
solution: |
  FROM alpine:3.22 AS base
  ENV APP_HOME=/app
  WORKDIR $APP_HOME
  CMD ["echo", "lint me"]
```

```task
id: heredoc-demo
title: A script from a heredoc
goal: |
  In `~/lab/m04/heredoc`, write a Dockerfile based on `alpine:3.22` that creates `/app/hello.sh` **with a `COPY` heredoc**, containing a script that prints `hello from a heredoc`. The image runs that script by default. Build it as `heredoc-demo`, with no build check warnings.
hints:
  - "`COPY <<EOF /app/hello.sh`, the script lines, then `EOF` on its own line."
  - "`CMD [\"sh\", \"/app/hello.sh\"]`"
checks:
  - name: The image prints the message
    run: docker run --rm heredoc-demo
    expect: hello from a heredoc
  - name: The Dockerfile uses a COPY heredoc and passes the checks
    run: cd /home/learner/lab/m04/heredoc && grep -cE '^COPY .*<<' Dockerfile && docker build --check . >/dev/null 2>&1 && echo clean
    match: '[1-9]\d*\nclean'
solution: |
  mkdir -p /home/learner/lab/m04/heredoc && cd /home/learner/lab/m04/heredoc
  cat > Dockerfile <<'OUTER'
  FROM alpine:3.22
  COPY <<EOF /app/hello.sh
  echo "hello from a heredoc"
  EOF
  CMD ["sh", "/app/hello.sh"]
  OUTER
  docker build -t heredoc-demo .
  cd ~
```

```task
id: rules-report
title: A report a pipeline can read
goal: |
  The button below writes `~/lab/m04/report/Dockerfile`, which breaks three build checks. Without building it, write the warnings to `~/lab/m04/report/rules.txt`, one per line, as the line number, a space and the rule name, in the order the check reports them. The first line is `1 FromAsCasing`.
hints:
  - "`docker build --call=check,format=json .` prints the warnings as JSON on standard output."
  - "Each warning has `ruleName` and `location.ranges[0].start.line`."
  - "`jq -r '.warnings[] | \"\\(.location.ranges[0].start.line) \\(.ruleName)\"'`"
setup: |
  rm -rf /home/learner/lab/m04/report && mkdir -p /home/learner/lab/m04/report && cd /home/learner/lab/m04/report
  printf 'FROM alpine:3.22 as build\nENV MODE production\nCMD echo report\n' > Dockerfile
checks:
  - name: rules.txt lists the three warnings
    run: cat /home/learner/lab/m04/report/rules.txt
    expect: |-
      1 FromAsCasing
      2 LegacyKeyValueFormat
      3 JSONArgsRecommended
  - name: The Dockerfile still breaks the same rules
    run: cd /home/learner/lab/m04/report && docker build --call=check,format=json . 2>/dev/null | jq -r '.warnings[] | "\(.location.ranges[0].start.line) \(.ruleName)"' | diff -q - rules.txt >/dev/null && echo same
    expect: same
solution: |
  cd /home/learner/lab/m04/report
  docker build --call=check,format=json . 2>/dev/null | jq -r '.warnings[] | "\(.location.ranges[0].start.line) \(.ruleName)"' > rules.txt
  cd ~
```
