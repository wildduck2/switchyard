---
id: release-and-verify
title: Release and verify
summary: Turn the image into a release. Push it to the registry, read its digest from the registry itself, and make compose.yaml deploy exactly that digest with no way to rebuild on the server. Then take the whole stack down and up to prove the data survives, and write the smoke test that tells you, in one command, whether a deployment works.
minutes: 15
objectives:
  - Push an image and read its digest from the registry
  - Deploy by digest, and make sure a deployment can never build
  - Prove that data survives `docker compose down` and `up`
  - Write a smoke test that fails loudly when any part of the stack is broken
sources:
  - title: docker image push
    url: https://docs.docker.com/reference/cli/docker/image/push/
  - title: docker compose config
    url: https://docs.docker.com/reference/cli/docker/compose/config/
  - title: docker buildx imagetools inspect
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/
resources:
  - title: "Compose file reference: image"
    url: https://docs.docker.com/reference/compose-file/services/#image
    kind: reference
    note: "Tags, digests, and how Compose decides whether to pull."
  - title: "Pin base image versions"
    url: https://docs.docker.com/build/building/best-practices/#pin-base-image-versions
    kind: docs
    note: "The same reasoning for FROM lines: tags move, digests do not."
  - title: "curl: --fail"
    url: https://curl.se/docs/manpage.html#-f
    kind: reference
    note: "Why smoke tests use curl -f: HTTP errors become a non-zero exit code."
  - title: "crane"
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/README.md
    kind: tool
    note: "A small CLI for registries: digests, copies and tag lists without a daemon."
---

## Release, then deploy what you released

Until now `compose.yaml` said `build: ./api`: whoever ran it built the image on the spot. That is right for development and wrong for a server, where a deployment should run **exactly** the artifact you tested, byte for byte. The release flow:

```diagram release-flow
```

The registry at `localhost:5000` is the same `registry:3` as in [[images-and-registries]]:

```console
$ docker run -d --name registry -p 5000:5000 registry:3
$ docker tag capstone/api:1.0.0 localhost:5000/capstone/api:1.0.0
$ docker push localhost:5000/capstone/api:1.0.0
The push refers to repository [localhost:5000/capstone/api]
32bef0b52008: Pushed
a9986cd6f37d: Pushed
08693f0e5690: Pushed
d2f05272023c: Pushed
776bdb191e7f: Pushed
1.0.0: digest: sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3 size: 856
```

`push` prints the digest. When you need it later, or in a script, ask the registry, which is what every server will do when it pulls:

```console
$ docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}'
sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
```

## Deploy by digest

In `compose.yaml`, the `api` service loses its `build:` line and names the release by digest:

```yaml
  api:
    <<: *hardening
    image: localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
```

Or, in one step:

```sh
digest=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
sed -i -e '/^    build: \.\/api$/d' -e "s#image: capstone/api:1.0.0#image: localhost:5000/capstone/api@$digest#" compose.yaml
```

Two things changed, and both matter:

- **The digest.** A tag like `1.0.0` should never move, but nothing enforces it; a digest cannot move. Whatever pulls this file gets the same bytes, on any server, today or in a year. A rollback is the same line with the previous digest.
- **No `build:`.** With `build:` present, `docker compose up --build` or a missing image quietly produces a *new* image on the server. Without it, the only way to get the API is to pull the release.

`docker compose config --images` shows what the project will run, after merging and interpolation:

```console
$ docker compose config --images
nginx:alpine
localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
redis:alpine
```

`nginx:alpine` and `redis:alpine` are still tags. A production file pins them the same way, for example `redis:alpine@sha256:…`, and updates them deliberately.

```quiz
id: why-no-build
question: Why remove `build:` from the `api` service when deploying by digest?
options:
  - Compose cannot combine build and a digest
  - text: So the server can never produce a different image than the one released; the only way to get the API is to pull the digest
    correct: true
  - Builds are slower than pulls
  - The registry rejects images that were built locally
explain: A deployment should run the artifact you tested, not a fresh build of the same source.
```

```command
id: config-images-cmd
question: Print the images the Compose project in the current folder will run.
accept:
  - docker compose config --images
pattern: '^docker compose config --images$'
```

## A tag moves; a digest cannot

That first bullet is worth proving rather than believing, because "a tag should never move" is a convention and conventions get broken by a tired person with push access. Push something else under the same tag:

```console
$ docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}'
sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
$ docker tag redis:alpine localhost:5000/capstone/api:1.0.0
$ docker push -q localhost:5000/capstone/api:1.0.0
$ docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}'
sha256:41a10b18bd238fa7837b1615b2b5b113edff1654233238ac82d87e6fb5531f44
```

The registry accepted it without a word. `1.0.0` now means a Redis. Anything deploying that tag would have picked it up on its next pull, and nothing in the file that asked for `1.0.0` changed. The digest, meanwhile, is untouched and still there:

```console
$ docker buildx imagetools inspect localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3 --format '{{.Manifest.Digest}}'
sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
$ docker run --rm --entrypoint sh localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3 -c 'grep -c hits /app/app.py'
2
```

A digest is the hash of the manifest, so asking for one either returns those exact bytes or fails; there is no third answer where it returns something else. That is the whole guarantee, and it is why the deployment pins the digest while the tag stays as a human-readable label pointing at it.

The other half of the guarantee is the failure. Ask for a digest the registry does not have and the pull stops before anything runs:

```console
$ docker pull localhost:5000/capstone/api@sha256:0000000000000000000000000000000000000000000000000000000000000000
Error response from daemon: failed to resolve reference "localhost:5000/capstone/api@sha256:0000…0000": localhost:5000/capstone/api@sha256:0000…0000: not found
```

A deployment that names a digest therefore fails loudly on a bad release instead of silently running the wrong thing. On the server, the pull is its own step, which is where that failure surfaces:

```console
$ docker compose pull api
 Image localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3 Pulling
 Image localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3 Pulled
```

And the registry's own API answers the two questions a human asks while debugging a release, without pulling anything:

```console
$ curl -s localhost:5000/v2/_catalog
{"repositories":["capstone/api"]}
$ curl -s localhost:5000/v2/capstone/api/tags/list
{"name":"capstone/api","tags":["1.0.0"]}
```

```quiz
id: digest-cannot-move
question: A colleague pushes a different image under the tag `1.0.0`. What happens to a stack whose `compose.yaml` pins `capstone/api@sha256:24d6…`?
options:
  - It picks up the new image on the next `docker compose pull`
  - text: Nothing; the digest still resolves to the same manifest, and the only way to change what runs is to edit the digest in the file
    correct: true
  - Compose refuses to start because the tag no longer matches the digest
  - The registry rejects the second push because the tag already exists
explain: A digest is the hash of the manifest, so it either returns those exact bytes or fails. Moving a tag cannot affect it.
```

## Prove it survives

`docker compose down` removes the containers and networks, but not named volumes ([[compose]]). Bringing the stack back from the digest should find every hit where it was:

```console
$ curl -s localhost:8100/hits
{"hits": 42}
$ docker compose down
$ docker compose up -d --wait
$ curl -s localhost:8100/hits
{"hits": 43}
$ docker inspect -f '{{.Config.Image}}' capstone-api-1
localhost:5000/capstone/api@sha256:24d6637e6278db34f56b92122007e0b334f37199916905d1f96fb494d659d2c3
```

`docker compose down -v` would have deleted `capstone_cache-data` too. It belongs in cleanup scripts for throwaway environments, never in a deployment.

```quiz
id: down-keeps
question: After `docker compose down` and `docker compose up -d`, why is the count still there?
options:
  - Redis stores data in the image
  - text: down removes containers and networks but keeps named volumes, and the new cache container mounts the same volume
    correct: true
  - Compose backs up volumes automatically
  - The API keeps the count in memory
explain: Only down -v removes the project's named volumes.
```

## A smoke test

Deployments need a yes-or-no answer. A **smoke test** is a short script that exercises the stack the way a user would and exits non-zero on the first problem, so it can gate a deployment or wake someone up. For HTTP, `curl -fsS -m 5` is the core: `-f` turns HTTP errors like `502` or `503` into a failed command, `-sS` hides progress but keeps error messages, and `-m 5` gives up after five seconds. That last one matters: when a backend is gone, the proxy may spend several seconds trying to reach it, and a smoke test that hangs is almost as bad as one that lies.

```sh
#!/bin/sh
set -e
status=$(curl -fsS -m 5 localhost:8100/healthz | jq -r .status)
[ "$status" = ok ] || { echo "FAIL: /healthz says $status"; exit 1; }
```

With `set -e`, any failing command ends the script with an error. The exercise below builds the full test.

```mistakes
- **Deploying tags**, or leaving `build:` in a production file.
- **Reading the digest from the local image store** instead of the registry the servers pull from.
- **`docker compose down -v` in a deployment script.** It deletes the data.
- **Declaring success when `up` returns** without checking that the application answers.
- **A smoke test that only checks one endpoint**, which passes while half the stack is broken.
- **No timeout on requests**, so a dead backend hangs the test instead of failing it.
```

## Practice

```task
id: release
title: Release 1.0.0 and deploy it by digest
goal: |
  The button below restores the hardened stack from Lesson 4, starts it, sets the hit counter to **41**, and starts a registry on `localhost:5000`. Then:

  - push `capstone/api:1.0.0` as `localhost:5000/capstone/api:1.0.0`
  - change `compose.yaml` so `api` runs `localhost:5000/capstone/api@<digest>` and has no `build:`
  - run `docker compose down`, then `docker compose up -d --wait`
setup: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/hardened.sh
  @include shared/registry.sh
  @include shared/up.sh
  docker exec capstone-cache-1 redis-cli set hits 41 >/dev/null
checks:
  - name: The registry has capstone/api:1.0.0
    run: curl -s localhost:5000/v2/capstone/api/tags/list | jq -r '.tags | index("1.0.0") != null'
    expect: "true"
  - name: compose.yaml deploys exactly that digest and cannot build
    run: cd /root/lab/m12 && d=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}') && docker compose config --images | grep -cxF "localhost:5000/capstone/api@$d"; docker compose config --format json | jq -r '.services.api.build // "no build"'
    expect: |-
      1
      no build
  - name: The running api uses the digest
    run: docker inspect -f '{{.Config.Image}}' capstone-api-1
    match: '^localhost:5000/capstone/api@sha256:[0-9a-f]{64}$'
  - name: The stack was taken down and up again, and the count survived
    run: v=$(docker volume inspect -f '{{.CreatedAt}}' capstone_cache-data | cut -c1-19 | tr T ' '); n=$(docker network inspect -f '{{.Created}}' capstone_front | cut -c1-19); [ "$n" \> "$v" ] && echo recreated; [ "$(curl -s localhost:8100/hits | jq -r .hits)" -gt 41 ] 2>/dev/null && echo persisted
    expect: |-
      recreated
      persisted
solution: |
  cd /root/lab/m12
  docker tag capstone/api:1.0.0 localhost:5000/capstone/api:1.0.0
  docker push localhost:5000/capstone/api:1.0.0
  digest=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
  sed -i -e '/^    build: \.\/api$/d' -e "s#image: capstone/api:1.0.0#image: localhost:5000/capstone/api@$digest#" compose.yaml
  docker compose config --images
  docker compose down
  docker compose up -d --wait
  cd /root
```

```exercise
id: smoke
title: A smoke test for the stack
prompt: |
  Write `smoke.sh`, a smoke test for the running capstone stack. Using only the public entrypoint `http://localhost:8100`, it must:

  - check that `/healthz` answers with `status` `ok` and `secret_loaded` `true`
  - call `/hits` twice and check that the second number is larger
  - print `PASS` as its last line and exit 0 when everything works, and exit non-zero otherwise
  - never wait more than 5 seconds for any single request

  The checker runs it against the healthy stack, then with the cache stopped, the API stopped, and the token unreadable.
file: /root/lab/m12/smoke.sh
lang: shell
starter: |
  #!/bin/sh
  # smoke test for the capstone stack
  set -e
  base=http://localhost:8100
lint:
  - name: Talks to the stack over HTTP
    match: 'curl'
  - name: Puts a time limit on requests
    match: '(^|\s)(-m|--max-time)[ =]?[0-9]'
before: |
  @include shared/files.sh
  @include shared/image.sh
  @include shared/hardened.sh
  @include shared/up.sh
  true
checks:
  - name: It passes on the healthy stack
    run: out=$(sh /root/lab/m12/smoke.sh 2>&1); echo "$? $(echo "$out" | tail -1)"
    expect: 0 PASS
  - name: It fails when the cache is down
    run: cd /root/lab/m12 && docker compose stop cache >/dev/null 2>&1; sh smoke.sh >/dev/null 2>&1; echo $?; docker compose start cache >/dev/null 2>&1
    match: '^[1-9][0-9]*$'
  - name: It fails when the API is down, within a few seconds
    run: cd /root/lab/m12 && docker compose stop api >/dev/null 2>&1; s=$(date +%s); timeout 20 sh smoke.sh >/dev/null 2>&1; r=$?; e=$(( $(date +%s) - s )); echo "$([ $r -ne 0 ] && echo failed) $([ $e -le 12 ] && echo bounded)"; docker compose up -d --wait >/dev/null 2>&1
    expect: failed bounded
  - name: It fails when the API cannot read its token
    run: f=/root/lab/m12/secrets/api_token.txt; m=$(stat -c %a $f); chmod 000 $f; sh /root/lab/m12/smoke.sh >/dev/null 2>&1; echo $?; chmod $m $f
    match: '^[1-9][0-9]*$'
solution: |
  #!/bin/sh
  # smoke test for the capstone stack
  set -e
  base=http://localhost:8100
  health=$(curl -fsS -m 5 "$base/healthz")
  [ "$(echo "$health" | jq -r .status)" = ok ] || { echo "FAIL: status is not ok"; exit 1; }
  [ "$(echo "$health" | jq -r .secret_loaded)" = true ] || { echo "FAIL: the token is not loaded"; exit 1; }
  a=$(curl -fsS -m 5 "$base/hits" | jq -r .hits)
  b=$(curl -fsS -m 5 "$base/hits" | jq -r .hits)
  [ "$b" -gt "$a" ] || { echo "FAIL: hits did not go up ($a, then $b)"; exit 1; }
  echo PASS
```
