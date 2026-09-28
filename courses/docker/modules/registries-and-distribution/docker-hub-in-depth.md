---
id: docker-hub-in-depth
title: Docker Hub in depth
summary: "Docker Hub is where `docker pull nginx` goes when you name no registry. Learn how it names repositories, which images someone stands behind, how to log in with access tokens instead of a password, and how its pull limits work: what counts as a pull, and how to read how many you have left from the registry's own headers."
minutes: 15
objectives:
  - Tell official, verified and personal repositories apart by name and badge
  - Log in to Docker Hub with a personal or organization access token, without the token reaching the process list
  - Read your remaining pulls from the rate-limit headers, and know which requests count
sources:
  - title: Docker Hub
    url: https://docs.docker.com/docker-hub/
  - title: Docker Hub usage and limits
    url: https://docs.docker.com/docker-hub/usage/
  - title: Personal access tokens
    url: https://docs.docker.com/security/access-tokens/
resources:
  - title: Trusted content
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
    kind: docs
    note: "Docker Official Images, Verified Publisher and Docker-Sponsored Open Source: what each program promises."
  - title: Organization access tokens
    url: https://docs.docker.com/enterprise/security/access-tokens/
    kind: docs
    note: "Tokens that belong to an organization rather than to a person, for CI and automation."
  - title: "Docker Hub pull usage and limits: checking your limit"
    url: https://docs.docker.com/docker-hub/usage/pulls/
    kind: docs
    note: "What counts as a pull, and the header check this lesson scripts."
---

## Namespaces and repositories

Every Docker Hub image lives in a **repository** inside a **namespace**. A name without a registry is a Docker Hub name, and a name without a namespace is in `library`, the namespace of the Docker Official Images:

| You type | Docker pulls | Namespace |
| --- | --- | --- |
| `redis:7` | `docker.io/library/redis:7` | `library`: Docker Official Images |
| `grafana/grafana` | `docker.io/grafana/grafana:latest` | an organization |
| `ada/tools:1` | `docker.io/ada/tools:1` | a personal account |

A namespace belongs to one account or one organization; only its members can push to it. A repository is **public**, which anyone can pull, or **private**, which only accounts you grant access can pull. Organizations give teams access to repositories instead of sharing a login.

Three host names are all Docker Hub. You meet each one in its own place:

- `docker.io` in image names;
- `registry-1.docker.io`, which serves the registry API;
- `https://index.docker.io/v1/`, the key under which `docker login` stores the credential in `~/.docker/config.json`.

## Content someone stands behind

Anyone can create an account and push an image called `ada/nginx`. Before you build on an image, check who publishes it. Docker Hub marks three kinds of publisher with a badge:

- **Docker Official Images**, in `library`: curated Dockerfiles in a public repository, reviewed, documented and rebuilt when their base or a security fix changes.
- **Verified Publisher**: images published by the software's vendor, with a verified identity.
- **Docker-Sponsored Open Source**: open source projects that Docker sponsors.

`docker search` queries Docker Hub from the command line, and can filter for official images:

```console
$ docker search --filter is-official=true --limit 3 alpine
NAME      DESCRIPTION                                     STARS     OFFICIAL
alpine    A minimal Docker image based on Alpine Linux…   11556     [OK]
$ docker search --format '{{.Name}} {{.IsOfficial}} {{.StarCount}}' --limit 3 postgres
postgres [OK] 15023
cimg/postgres  9
circleci/postgres  35
```

The verified and sponsored badges show only on the website, where the search has a **Trusted content** filter. Stars and pull counts measure popularity, not trust.

```quiz
id: library-namespace
question: "A Dockerfile says `FROM node:22`. Which repository does the build pull?"
options:
  - text: "`docker.io/library/node`, the Docker Official Image"
    correct: true
  - text: "`docker.io/node/node`, published by the Node.js project"
    why: "A name without a namespace is in library, not in a namespace named after the image."
  - text: "Whichever repository called node has the most pulls"
    why: "Names are exact. Nothing is chosen by popularity."
explain: "No registry means docker.io; no namespace means library."
```

## Access tokens instead of passwords

`docker login` with no options starts a **web-based login**: it prints a one-time code and waits while you confirm it in a browser.

```console
$ docker login

USING WEB-BASED LOGIN

i Info → To sign in with credentials on the command line, use 'docker login -u <username>'

Your one-time device confirmation code is: XXXX-XXXX
Press ENTER to open your browser or submit your device code here: https://login.docker.com/activate

Waiting for authentication in the browser…
```

Scripts, CI jobs and servers have no browser. They log in with an **access token**, which you create in Docker Hub's account settings and use in place of the password:

- **Personal access tokens** act as you. Each has an expiry date and an access level, such as *Read-only*, *Read & Write*, or *Public Repo Read-only*. With two-factor authentication or single sign-on turned on, a token is the only way to log in from the command line.
- **Organization access tokens** belong to an organization, not to a person, so automation keeps working when that person leaves. They are scoped to the organization's repositories.

A token can be revoked alone, without changing a password, and its access level limits the damage if it leaks. Give each machine its own token with the lowest level it needs: *Read-only* for a server that pulls, *Read & Write* for the CI job that pushes.

Pass the token on standard input. As a command-line argument it would show in the process list and in shell history:

```sh
printf '%s' "$HUB_TOKEN" | docker login -u ada --password-stdin
```

```command
id: login-stdin
question: "Log in to Docker Hub as **ada**, reading the token from the file `/run/secrets/hub_token` on standard input."
accept:
  - docker login -u ada --password-stdin < /run/secrets/hub_token
  - cat /run/secrets/hub_token | docker login -u ada --password-stdin
  - docker login --username ada --password-stdin < /run/secrets/hub_token
pattern: '^(cat /run/secrets/hub_token \| )?docker login (-u|--username)[ =]ada --password-stdin( < ?/run/secrets/hub_token)?$'
placeholder: docker login …
```

```quiz
id: token-level
question: "A deployment server only ever pulls your organization's private images. Which credential should it have?"
options:
  - text: "An organization access token with read-only access to the images it runs"
    correct: true
  - text: "The password of the engineer who set the server up"
    why: "It stops working when they leave, can do everything they can, and cannot be revoked alone."
  - text: "A personal access token with Read, Write & Delete, so it never lacks a permission"
    why: "A leak would let an attacker overwrite or delete your images. Give the least access that works."
explain: "Tokens that belong to the organization, one per machine, with the least access it needs."
```

## Pull limits

Docker Hub limits how many images an address or account pulls in a window of time. Anonymous pulls are counted per IP address, and authenticated pulls per account, with higher or no limits on paid plans. The numbers change over time; the registry reports yours in every manifest response.

Asking takes two requests. The registry first sends you to its token server:

```console
$ curl -si https://registry-1.docker.io/v2/ | grep -i www-authenticate
www-authenticate: Bearer realm="https://auth.docker.io/token",service="registry.docker.io"
```

```diagram hub-token-flow
The client asks the token server for a token for a scope, then sends it to the registry. The manifest response carries the rate-limit headers.
```

An anonymous token for pulling one repository comes from that realm, and it is valid for 300 seconds. Then a **HEAD** request for a manifest returns the headers without downloading anything:

```sh
repo=library/alpine
token=$(curl -s "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" | jq -r .token)
curl -sI -H "Authorization: Bearer $token" https://registry-1.docker.io/v2/$repo/manifests/latest | grep -i ratelimit
```

```console
$ curl -sI -H "Authorization: Bearer $token" https://registry-1.docker.io/v2/$repo/manifests/latest | grep -i ratelimit
ratelimit-limit: 100;w=3600
ratelimit-remaining: 92;w=3600
```

`limit;w=seconds` is the number of pulls allowed in a window of that many seconds; `ratelimit-remaining` is what is left of it. What counts:

- **A GET of a manifest counts** as a pull. A `docker pull` of a multi-platform image fetches the index and one manifest, which counts once.
- **HEAD requests do not count**, which is why the check above uses one, and neither do layer downloads.
- **Images you already have cost nothing to run.** `docker run` pulls only what is missing; `docker pull` and `--pull always` ask the registry again.

When the limit is reached, pulls fail with `toomanyrequests`. The fixes, in order: log in, so pulls count against your account instead of a shared address; stop pulling what you already have; and put a cache in front of Docker Hub, which [[engine-administration]] configured as a mirror and the lesson on pull-through caches builds. Your sandbox already has one: its nodes pull through a cache, so most of your pulls here never reach Docker Hub.

```quiz
id: what-counts
question: "Which of these requests to Docker Hub counts against your pull limit?"
options:
  - text: "GET /v2/library/nginx/manifests/latest"
    correct: true
  - text: "HEAD /v2/library/nginx/manifests/latest"
    why: "HEAD requests are not counted; they are how you check the limit without spending it."
  - text: "GET /v2/library/nginx/blobs/sha256:…"
    why: "Layer downloads are not counted: the manifest GET before them was."
  - text: "The request to auth.docker.io for a token"
    why: "Tokens are free. Only manifest GETs count."
explain: "A pull is a manifest GET."
```

## Practice

```exercise
id: hub-remaining
title: How many pulls are left?
prompt: |
  Write `/root/lab/reg/hub-remaining.sh`, which prints how many anonymous pulls this address has left on Docker Hub, as one line such as `remaining: 92`. Checking must not spend a pull.
file: /root/lab/reg/hub-remaining.sh
lang: shell
starter: |
  #!/bin/sh
  # prints how many anonymous Docker Hub pulls this address has left
  repo=library/alpine
lint:
  - name: Asks auth.docker.io for a token
    match: auth\.docker\.io/token
  - name: Uses a HEAD request, which is not counted
    match: (curl[^\n]*\s(-[a-zA-Z]*I[a-zA-Z]*|--head)\b|-X\s*HEAD)
checks:
  - name: The script prints the remaining pulls
    run: sh /root/lab/reg/hub-remaining.sh
    match: 'remaining: \d+'
setup: mkdir -p /root/lab/reg
solution: |
  #!/bin/sh
  # prints how many anonymous Docker Hub pulls this address has left
  repo=library/alpine
  token=$(curl -s "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" | jq -r .token)
  curl -sI -H "Authorization: Bearer $token" "https://registry-1.docker.io/v2/$repo/manifests/latest" |
    tr -d '\r' | awk -F': ' 'tolower($1) == "ratelimit-remaining" { split($2, v, ";"); print "remaining: " v[1] }'
```

```task
id: hub-token-login
title: Log in with an access token
optional: true
goal: |
  You need a Docker Hub account for this one. Create a **personal access token** with the *Read-only* access level and an expiry date, then log in to Docker Hub in the sandbox with it, passing it on standard input. Once the check passes, `docker logout` removes it again.
hints:
  - "Account settings → Personal access tokens → Generate new token."
  - "`docker login -u YOUR_USERNAME --password-stdin`, then paste the token and press Ctrl-D."
checks:
  - name: The client has a Docker Hub credential
    run: jq -r '.auths | has("https://index.docker.io/v1/")' ~/.docker/config.json
    expect: "true"
```

```mistakes Common mistakes
- **Logging in with your password in scripts.** It fails once two-factor authentication is on, and cannot be revoked alone. Use a token.
- **`docker login -p TOKEN`.** The token lands in the process list and shell history; use `--password-stdin`.
- **Checking the limit with GET.** It spends a pull; use HEAD.
- **Anonymous pulls from CI runners that share an address.** They share one limit. Log in, or pull through a cache.
```
