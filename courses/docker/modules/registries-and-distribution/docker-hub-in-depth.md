---
id: docker-hub-in-depth
title: Docker Hub in depth
summary: "Docker Hub is where `docker pull nginx` goes when you name no registry. How its names expand, the trusted content programs, docker search with every flag (against a stand-in), access tokens and what docker login stores, and the pull limit read from a real token and real headers, with what counted and what didn't."
minutes: 32
objectives:
  - Tell official, verified and personal repositories apart by name and badge
  - Log in to Docker Hub with a personal or organization access token, without the token reaching the process list
  - Read your remaining pulls from the rate-limit headers, and know which requests count
  - Search a registry with filters, limits and templates, and explain why a filter can return fewer rows than the limit
  - Decode an anonymous Docker Hub token and read its scope and pull limit
  - Explain what `docker login` stores without a credential helper, and why `--password-stdin`
sources:
  - title: Docker Hub
    url: https://docs.docker.com/docker-hub/
  - title: Docker Hub usage and limits
    url: https://docs.docker.com/docker-hub/usage/
  - title: Access tokens
    url: https://docs.docker.com/security/access-tokens/
  - title: docker login
    url: https://docs.docker.com/reference/cli/docker/login/
  - title: docker search
    url: https://docs.docker.com/reference/cli/docker/search/
resources:
  - title: Trusted content
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
    kind: docs
    note: "Docker Official Images, Verified Publisher and Docker-Sponsored Open Source: what each program promises."
  - title: Organization access tokens
    url: https://docs.docker.com/security/access-tokens/organization-access-tokens/
    kind: docs
    note: "Tokens that belong to an organization rather than to a person, for CI and automation."
  - title: "Docker Hub pull usage and limits: checking your limit"
    url: https://docs.docker.com/docker-hub/usage/pulls/
    kind: docs
    note: "What counts as a pull, and the header check this lesson scripts."
---
## Namespaces and repositories

"A Docker Hub repository is a collection of container images, enabling you to store, manage, and share Docker images publicly or privately" (from the docs). Every repository lives in a **namespace**. A name without a registry is a Docker Hub name, and a name without a namespace is in `library`, the namespace of the Docker Official Images:

| You type | Docker pulls | Namespace |
| --- | --- | --- |
| `redis:7` | `docker.io/library/redis:7` | `library`: Docker Official Images |
| `grafana/grafana` | `docker.io/grafana/grafana:latest` | an organization |
| `ada/tools:1` | `docker.io/ada/tools:1` | a personal account |

```console runnable
$ docker pull -q busybox; docker pull -q library/busybox:latest; docker pull -q docker.io/library/busybox:latest
docker.io/library/busybox:latest
docker.io/library/busybox:latest
docker.io/library/busybox:latest
```

Three spellings, one image. `docker pull` prints the full name it resolved, and all three are `docker.io/library/busybox:latest`.

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}}  {{.ID}}' busybox
busybox:latest  fd7dc98638c8
```

The store holds it once, under its short name. A namespace belongs to one account or one organization, and only its members can push to it. A repository is **public**, which anyone can pull, or **private**, which only accounts you grant access can pull.

Three host names are all Docker Hub, each in its own place:

```console runnable
$ docker info -f '{{.IndexServerAddress}}'; docker info -f '{{json .RegistryConfig.Mirrors}}'
https://index.docker.io/v1/
["http://mirror:5000/"]
```

- **`docker.io`** in image names.
- **`registry-1.docker.io`**, which serves the registry API (the requests below).
- **`https://index.docker.io/v1/`**, the daemon's `IndexServerAddress`: the key under which `docker login` stores a Docker Hub credential.

The second line is your sandbox's daemon configuration: a **registry mirror**, `http://mirror:5000/`. Pulls from Docker Hub go there first, so most of your pulls here never reach Docker Hub. *Registry mirrors, insecure registries and proxies* in [[engine-administration]] set that up, and *Pull-through caches* in this module builds one.

## Content someone stands behind

Anyone can create an account and push an image called `ada/nginx`. Before you build on an image, check who publishes it. Docker Hub's **trusted content** has four programs, each with its own badge on the website (from the docs, *Trusted content*):

- **Docker Official Images**, in `library`: "a curated set of Docker repositories hosted on Docker Hub". Each repository's description lists its supported tags with links to the Dockerfiles that built them.
- **Docker Hardened Images**: "minimal, secure, and production-ready container base and application images maintained by Docker", with signed SBOMs and provenance.
- **Verified Publisher**: "high-quality images from commercial publishers verified by Docker".
- **Docker-Sponsored Open Source**: "images that are published and maintained by open-source projects sponsored by Docker".

Stars and pull counts measure popularity, not trust.

### docker search

`docker search` sends a search to a registry's `/v1/search` endpoint; with no registry in the term, that's Docker Hub ("Search Docker Hub for images", from the docs). So that the output here doesn't depend on Docker Hub's live data, this lesson runs a **stand-in** on the node: a few lines of Python serving made-up results on `localhost:5055`, which the term names as the registry. The daemon speaks the same protocol to it.

```python
# A stand-in for Docker Hub's search endpoint and a login check, for this lesson only.
import base64, json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

DATA = [
    {"name": "alpine", "description": "A minimal image based on Alpine Linux with a complete package index", "star_count": 11000, "is_official": True, "is_automated": False},
    {"name": "lab-org/alpine-python", "description": "Alpine with Python 3", "star_count": 120, "is_official": False, "is_automated": False},
    {"name": "lab-org/alpine-tools", "description": "Alpine with curl, jq and git", "star_count": 42, "is_official": False, "is_automated": False},
    {"name": "lab-user/alpine-dev", "description": "My dev box", "star_count": 3, "is_official": False, "is_automated": False},
]
LOGIN = "Basic " + base64.b64encode(b"lab-user:labpass").decode()

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        print("GET", self.path, file=sys.stderr, flush=True)
        if url.path == "/v1/search":
            q = parse_qs(url.query)
            term, n = q["q"][0], int(q.get("n", ["25"])[0])
            results = [d for d in DATA if term in d["name"]][:n]
            self.reply(200, {"num_results": len(results), "query": term, "results": results})
        elif url.path == "/v2/":
            if self.headers.get("Authorization") == LOGIN:
                self.reply(200, {})
            else:
                self.reply(401, {"errors": [{"code": "UNAUTHORIZED"}]}, {"WWW-Authenticate": 'Basic realm="lab"'})
        else:
            self.reply(404, {})

    def reply(self, code, body, headers={}):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        for k, v in headers.items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", 5055), Handler).serve_forever()
```

```console runnable
$ docker search localhost:5055/alpine
NAME                    DESCRIPTION                                     STARS     OFFICIAL
alpine                  A minimal image based on Alpine Linux with a…   11000     [OK]
lab-org/alpine-python   Alpine with Python 3                            120
lab-org/alpine-tools    Alpine with curl, jq and git                    42
lab-user/alpine-dev     My dev box                                      3
```

Four columns: `NAME`, `DESCRIPTION` cut short with `…`, `STARS`, and `OFFICIAL`, which says `[OK]` for `is_official`. That is all a search result carries (from the source, `api/types/registry/search.go`):

```go
type SearchResult struct {
	// StarCount indicates the number of stars this repository has
	StarCount int `json:"star_count"`
	// IsOfficial is true if the result is from an official repository.
	IsOfficial bool `json:"is_official"`
	// Name is the name of the repository
	Name string `json:"name"`
	// IsAutomated indicates whether the result is automated.
	//
	// Deprecated: the "is_automated" field is deprecated and will always be "false".
	IsAutomated bool `json:"is_automated"`
	// Description is a textual description of the repository
	Description string `json:"description"`
}
```

There is no field for Verified Publisher, Sponsored OSS or Hardened Images: those badges show only on the website, where the search has a **Trusted content** filter.

```console runnable
$ docker search --no-trunc --filter is-official=true localhost:5055/alpine
NAME      DESCRIPTION                                                           STARS     OFFICIAL
alpine    A minimal image based on Alpine Linux with a complete package index   11000     [OK]
```

- **`--no-trunc`**: the whole description.
- **`--filter is-official=true`**: official repositories only. The other filters are `stars=N` (at least N stars) and `is-automated`, deprecated (from the docs).

```console runnable
$ docker search --filter stars=40 localhost:5055/alpine; docker search --limit 2 localhost:5055/alpine
NAME                    DESCRIPTION                                     STARS     OFFICIAL
alpine                  A minimal image based on Alpine Linux with a…   11000     [OK]
lab-org/alpine-python   Alpine with Python 3                            120
lab-org/alpine-tools    Alpine with curl, jq and git                    42
NAME                    DESCRIPTION                                     STARS     OFFICIAL
alpine                  A minimal image based on Alpine Linux with a…   11000     [OK]
lab-org/alpine-python   Alpine with Python 3                            120
```

`--filter stars=40` keeps 11000, 120 and 42 and drops 3. `--limit 2` returns two results.

```console runnable
$ docker search --format '{{.Name}}: {{.StarCount}} {{.IsOfficial}}' localhost:5055/alpine
alpine: 11000 [OK]
lab-org/alpine-python: 120
lab-org/alpine-tools: 42
lab-user/alpine-dev: 3
```

`--format` takes a Go template with `.Name`, `.Description`, `.StarCount` and `.IsOfficial`. `.IsOfficial` prints `[OK]` or nothing, not `true` or `false`. The CLI's formatter does both, and cuts descriptions to 45 characters, the `…` included (from the source, `cli/command/registry/formatter_search.go`):

```go
func (c *searchContext) Description() string {
	desc := strings.ReplaceAll(c.s.Description, "\n", " ")
	desc = strings.ReplaceAll(desc, "\r", " ")
	if c.trunc {
		desc = formatter.Ellipsis(desc, 45)
	}
	return desc
}

func (c *searchContext) StarCount() string {
	return strconv.Itoa(c.s.StarCount)
}

func (c *searchContext) formatBool(value bool) string {
	switch {
	case value && c.json:
		return "true"
	case value:
		return "[OK]"
	case c.json:
		return "false"
	default:
		return ""
	}
}
```

`--format json` sets `c.json`, and then the field is `true` or `false`.

```console runnable
$ docker search --format 'table {{.Name}}\t{{.IsOfficial}}' --filter stars=100 --limit 3 localhost:5055/alpine
NAME                    OFFICIAL
alpine                  [OK]
lab-org/alpine-python
```

`--limit 3` with `--filter stars=100`: only **two** rows. The log shows why:

```console runnable
$ cat searchd.log
GET /v1/_ping
GET /v1/search?q=alpine&n=25
GET /v1/_ping
GET /v1/search?q=alpine&n=25
GET /v1/_ping
GET /v1/search?q=alpine&n=25
GET /v1/_ping
GET /v1/search?q=alpine&n=2
GET /v1/_ping
GET /v1/search?q=alpine&n=25
GET /v1/_ping
GET /v1/search?q=alpine&n=3
```

Each search is two requests: `/v1/_ping`, then `/v1/search` with `q`, the term, and `n`, the limit, `25` when you give none ("the default is set by the daemon", from the docs). `--limit 3` asked the registry for three results, and the daemon applied the `stars` filter to those three, removing `lab-org/alpine-tools` (42 stars). A filter never fetches more results to make up the number.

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

```quiz
id: search-limit-filter
question: "`docker search --limit 5 --filter is-official=true redis` prints one row. What can you conclude?"
options:
  - Docker Hub has exactly one official image whose name contains redis
  - text: "Of the first five results Docker Hub returned, one is official"
    correct: true
  - The search failed for the other four
  - "`--limit` is ignored when a filter is set"
explain: "The limit is sent to the registry as `n`; the daemon filters the results it got back."
```

## Logging in: tokens instead of passwords

"For Docker Hub, the `docker login` command uses a device code flow by default, unless the `--username` flag is specified" (from the docs): it prints a one-time code and a URL, `https://login.docker.com/activate`, and waits while you confirm the code in a browser.

Scripts, CI jobs and servers have no browser. They log in with an **access token**, which you create on Docker's website and give where a password goes. "Use a token for the Docker CLI, automation, and any account that has two-factor authentication (2FA) or enforced single sign-on (SSO), because password sign-in to the CLI is not supported in those cases" (from the docs). Two kinds:

- **Personal access tokens (PATs)** act as you. Each has a description, an **expiration date** and **access permissions: Read, Write, or Delete**. "You can't edit the expiration date on an existing personal access token" (from the docs): you create a new one. A token can be deactivated or deleted alone, without changing your password.
- **Organization access tokens (OATs)** belong to an organization, not a person, so automation keeps working when someone leaves. Each is given access per repository, and "OATs have their own Docker Hub rate limits, not counting against personal accounts". They need a Team or Business subscription, and "Organization access tokens are incompatible with Docker Desktop and Image Access Management" (from the docs).

Give each machine its own token with the least access it needs: Read for a server that pulls, Read and Write for the CI job that pushes.

### What docker login does with it

Logging in to Docker Hub needs an account, so the mechanics are shown against the stand-in, which also answers `/v2/` and accepts `lab-user` with the password `labpass`. `DOCKER_CONFIG` points the client at a configuration directory of its own:

```console runnable
$ mkdir -p cfg; DOCKER_CONFIG=$PWD/cfg docker login -u lab-user -p labpass localhost:5055
WARNING! Using --password via the CLI is insecure. Use --password-stdin.

WARNING! Your credentials are stored unencrypted in '/home/learner/lab/hub/cfg/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
```

With `-p`, the client warns: `Using --password via the CLI is insecure`. A password on the command line is visible to every user of the machine in the process list while the command runs, and stays in your shell history.

```console runnable
$ DOCKER_CONFIG=$PWD/cfg docker logout localhost:5055; printf 'labpass' | DOCKER_CONFIG=$PWD/cfg docker login -u lab-user --password-stdin localhost:5055; cat cfg/config.json; echo
Removing login credentials for localhost:5055

WARNING! Your credentials are stored unencrypted in '/home/learner/lab/hub/cfg/config.json'.
Configure a credential helper to remove this warning. See
https://docs.docker.com/go/credential-store/

Login Succeeded
{
	"auths": {
		"localhost:5055": {
			"auth": "bGFiLXVzZXI6bGFicGFzcw=="
		}
	}
}
```

`--password-stdin` reads it from standard input instead: "Using `STDIN` prevents the password from ending up in the shell's history, or log-files" (from the docs). The second warning matters as much: with no credential helper configured, the login lands in `config.json`, under the registry's address:

```console runnable
$ jq -r '.auths["localhost:5055"].auth' cfg/config.json | base64 -d; echo
lab-user:labpass
```

`auth` is only **base64**, not encryption: `lab-user:labpass`. "If you don't configure a credential store, Docker stores credentials in the `config.json` file in a base64-encoded format. This method is less secure than configuring and using a credential store" (from the docs). "If you use Docker Desktop, credentials are automatically saved to the native keychain of your operating system" (from the docs); *TLS and authentication* in this module sets one up on Linux.

```console runnable
$ printf 'wrong' | DOCKER_CONFIG=$PWD/cfg docker login -u lab-user --password-stdin localhost:5055; echo "exit $?"
Error response from daemon: login attempt to http://localhost:5055/v2/ failed with status: 401 Unauthorized
exit 1
```

A wrong password: `login attempt to http://localhost:5055/v2/ failed with status: 401 Unauthorized`, exit 1, and nothing is stored.

```console runnable
$ DOCKER_CONFIG=$PWD/cfg docker logout localhost:5055; cat cfg/config.json; echo
Removing login credentials for localhost:5055
{
	"auths": {}
}
```

`docker logout` removes the entry. It doesn't contact the registry:

```console runnable
$ grep -v search searchd.log
GET /v2/
GET /v2/
GET /v2/
GET /v2/
GET /v2/
GET /v2/
```

Six requests for three logins: each login asks `/v2/` once without credentials, gets `401` with a challenge, and asks again with them. For Docker Hub, the same command with a token is `docker login -u ada --password-stdin`, and the entry is stored under `https://index.docker.io/v1/`.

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
  - text: "An organization access token with read access to the repositories it runs"
    correct: true
  - text: "The password of the engineer who set the server up"
    why: "It stops working when they leave, can do everything they can, and cannot be revoked alone."
  - text: "A personal access token with Read, Write and Delete, so it never lacks a permission"
    why: "A leak would let an attacker overwrite or delete your images. Give the least access that works."
explain: "Tokens that belong to the organization, one per machine, with the least access it needs."
```

```quiz
id: config-base64
question: "Without a credential helper, what protects the password in `~/.docker/config.json`?"
options:
  - Encryption with a key in the Docker daemon
  - text: Nothing but the file's permissions; it is base64-encoded
    correct: true
  - It is hashed, so it can't be read back
  - Docker stores only a short-lived token
explain: "`base64 -d` turns `auth` back into `user:password`. Use a credential helper."
```

## Pull limits

Docker Hub limits how many pulls an address or account makes (from the docs, *Docker Hub usage and limits*):

| User type | Pull rate limit per 6 hours |
| --- | --- |
| Business, Team, Pro (authenticated) | Unlimited |
| Personal (authenticated) | 200 |
| Unauthenticated users | 100 per IPv4 address or IPv6 /64 subnet |

The registry reports yours in its responses. Reading them takes the same requests a pull makes, so here is a pull's conversation with Docker Hub, by hand.

### The token

```console runnable
$ curl -sI https://registry-1.docker.io/v2/ | grep -i -E '^(HTTP|www-authenticate|docker-distribution)'
HTTP/2 401
docker-distribution-api-version: registry/2.0
www-authenticate: Bearer realm="https://auth.docker.io/token",service="registry.docker.io"
```

The registry answers `/v2/` with `401` and a `www-authenticate` header: get a **Bearer** token from `realm`, `https://auth.docker.io/token`, for the `service` `registry.docker.io`.

```console runnable
$ curl -sI https://registry-1.docker.io/v2/ratelimitpreview/test/manifests/latest | grep -i -E '^(HTTP|www-authenticate)'
HTTP/2 401
www-authenticate: Bearer realm="https://auth.docker.io/token",service="registry.docker.io",scope="repository:ratelimitpreview/test:pull"
```

A manifest request adds the `scope` it needs: `repository:ratelimitpreview/test:pull`. (`ratelimitpreview/test` is the repository the docs use for checking limits.)

```diagram hub-token-flow
The client asks the token server for a token for a scope, then sends it to the registry. The manifest response carries the rate-limit headers.
```

```console runnable
$ curl -s 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:ratelimitpreview/test:pull' > tok.json; jq '{expires_in, issued_at, token: (.token[0:12] + "…"), same_as_access_token: (.token == .access_token)}' tok.json
{
  "expires_in": 300,
  "issued_at": "2026-10-05T03:33:11.085066775Z",
  "token": "eyJhbGciOiJS…",
  "same_as_access_token": true
}
```

The token server answers anyone, without a login: `expires_in` 300 seconds, `issued_at`, and the token itself (only its first 12 characters shown), sent twice, as `token` and as `access_token`. It is a **JWT**: three base64url parts joined by dots, a header, the claims, and a signature. A few lines of Python print the first two:

```console runnable
$ cat jwt.py
# Prints the header and claims of a JWT read on standard input.
import base64, json, sys

def part(s):
    s += "=" * (-len(s) % 4)
    return json.loads(base64.urlsafe_b64decode(s))

header, payload = (part(p) for p in sys.stdin.read().strip().split(".")[:2])
if len(sys.argv) > 1:
    print(json.dumps(payload[sys.argv[1]]))
else:
    header["x5c"] = "%d certificates" % len(header.get("x5c", []))
    print(json.dumps(header))
    print(json.dumps(payload, indent=2))
```

```console runnable
$ jq -r .token tok.json | python3 jwt.py | grep -v '"jti"'
{"alg": "RS256", "typ": "JWT", "x5c": "1 certificates"}
{
  "access": [
    {
      "actions": [
        "pull"
      ],
      "name": "ratelimitpreview/test",
      "parameters": {
        "pull_limit": "100",
        "pull_limit_interval": "21600",
        "registry_region": "us-east-1"
      },
      "type": "repository"
    }
  ],
  "aud": "registry.docker.io",
  "exp": 1791171491,
  "iat": 1791171191,
  "iss": "auth.docker.io",
  "nbf": 1791170891,
  "sub": ""
}
```

- **header**: signed with `RS256`, with the signing certificate in `x5c`.
- **`access`**: what the token allows. `pull` on the repository `ratelimitpreview/test`, with **`pull_limit` 100** and **`pull_limit_interval` 21600** (6 hours, as in the docs).
- **`aud`** `registry.docker.io` and **`iss`** `auth.docker.io`: for whom, and from whom.
- **`sub`** empty: anonymous.
- **`iat`**, **`exp`**, **`nbf`**: issued at, expires at (`iat` + 300), and not valid before (`iat` − 300).

```console runnable
$ curl -s 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/alpine:pull,push' | jq -r .token | python3 jwt.py access
[{"actions": ["pull"], "name": "library/alpine", "parameters": {"pull_limit": "100", "pull_limit_interval": "21600", "registry_region": "us-east-1"}, "type": "repository"}]
```

Ask anonymously for `pull,push` on `library/alpine`, and the token grants only `pull`. The token server doesn't refuse; it leaves out what you may not do, and the registry would refuse the push.

### The headers

"These headers are returned on both GET and HEAD requests. Using GET emulates a real pull and counts towards the limit. Using HEAD won't" (from the docs).

```console runnable
$ TOKEN=$(jq -r .token tok.json); for i in 1 2; do curl -sI -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/ratelimitpreview/test/manifests/latest | grep -i -E '^(HTTP|content-type|ratelimit-)'; done
HTTP/2 200
content-type: application/vnd.docker.distribution.manifest.v2+json
ratelimit-limit: 100;w=3600
ratelimit-remaining: 98;w=3600
HTTP/2 200
content-type: application/vnd.docker.distribution.manifest.v2+json
ratelimit-limit: 100;w=3600
ratelimit-remaining: 98;w=3600
```

Two **HEAD** requests: `200`, the manifest's media type, and two rate-limit headers:

- **`ratelimit-limit: 100;w=3600`**: 100 pulls per window of 3600 seconds.
- **`ratelimit-remaining: 98;w=3600`**: what is left of it, the same after both requests.

The header says `w=3600`, one hour, while the docs and the token's own `pull_limit_interval` say 21600, six hours. Read the header for the window that is applied to you.

### What counts

"Version checks do not count towards usage pricing. A pull for a normal image makes one pull for a single manifest. A pull for a multi-arch image will count as one pull for each different architecture" (from the docs). Measured, step by step, on `alpine:3.22`:

```console runnable
$ curl -s 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/alpine:pull' > atok.json; TOKEN=$(jq -r .token atok.json); curl -sI -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/library/alpine/manifests/3.22 | grep -i -E '^(HTTP|content-type|docker-content-digest|ratelimit-remaining)'
HTTP/2 200
content-type: application/vnd.oci.image.index.v1+json
docker-content-digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
ratelimit-remaining: 98;w=3600
```

A HEAD for the tag: an **index** (`application/vnd.oci.image.index.v1+json`) with its digest. Still 98.

```console runnable
$ TOKEN=$(jq -r .token atok.json); curl -s -D headers.txt -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.oci.image.index.v1+json' https://registry-1.docker.io/v2/library/alpine/manifests/3.22 > index.json; grep -i -E '^(HTTP|ratelimit-remaining)' headers.txt; jq -r '.manifests[] | select(.platform.architecture=="amd64") | .digest' index.json
HTTP/2 200
ratelimit-remaining: 98;w=3600
sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
```

A **GET** of the index, as `docker pull` makes first. Its own response says 98, and the amd64 manifest's digest comes from the index.

```console runnable
$ TOKEN=$(jq -r .token atok.json); curl -sI -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/library/alpine/manifests/3.22 | grep -i -E '^ratelimit-remaining'
ratelimit-remaining: 98;w=3600
```

Still 98: fetching the index didn't count.

```console runnable
$ TOKEN=$(jq -r .token atok.json); D=$(jq -r '.manifests[] | select(.platform.architecture=="amd64") | .digest' index.json); curl -s -D headers.txt -o /dev/null -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.oci.image.manifest.v1+json' https://registry-1.docker.io/v2/library/alpine/manifests/$D; grep -i -E '^(HTTP|content-type|ratelimit-remaining)' headers.txt
HTTP/2 200
content-type: application/vnd.oci.image.manifest.v1+json
ratelimit-remaining: 97;w=3600
```

A GET of the **amd64 manifest**, by digest: 97. That one counted.

```console runnable
$ TOKEN=$(jq -r .token atok.json); D=$(jq -r '.manifests[] | select(.platform.architecture=="arm64") | .digest' index.json); curl -s -D headers.txt -o /dev/null -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.oci.image.manifest.v1+json' https://registry-1.docker.io/v2/library/alpine/manifests/$D; grep -i -E '^(HTTP|ratelimit-remaining)' headers.txt
HTTP/2 200
ratelimit-remaining: 97;w=3600
```

A GET of the **arm64 manifest**: its response still says 97.

```console runnable
$ TOKEN=$(jq -r .token atok.json); curl -s -D headers.txt -o /dev/null -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/library/alpine/blobs/$(jq -r '.manifests[0].digest' index.json); grep -i -E '^(HTTP|ratelimit-remaining)' headers.txt
HTTP/2 307
```

A request on the **blob** endpoint, which layers are downloaded from, with a digest from the index: `307`, a redirect to the storage that serves blobs, and no rate-limit headers.

A minute later, in a second capture, with a new token:

```console runnable
$ curl -s 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/alpine:pull' > atok.json; TOKEN=$(jq -r .token atok.json); curl -s -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.oci.image.index.v1+json' https://registry-1.docker.io/v2/library/alpine/manifests/3.22 > index.json; curl -sI -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/library/alpine/manifests/3.22 | grep -i '^ratelimit-remaining'
ratelimit-remaining: 96;w=3600
```

An index GET and a HEAD: **96**. One more pull was counted since the last check: the arm64 manifest late, or this index GET; the headers can't tell which.

```console runnable
$ TOKEN=$(jq -r .token atok.json); D=$(jq -r '.manifests[] | select(.platform.architecture=="amd64") | .digest' index.json); curl -s -o /dev/null -H "Authorization: Bearer $TOKEN" -H 'Accept: application/vnd.oci.image.manifest.v1+json' https://registry-1.docker.io/v2/library/alpine/manifests/$D; curl -sI -H "Authorization: Bearer $TOKEN" https://registry-1.docker.io/v2/library/alpine/manifests/3.22 | grep -i '^ratelimit-remaining'
ratelimit-remaining: 96;w=3600
```

The amd64 manifest again: still 96. The counter is Docker Hub's own, and it doesn't promise to move by one on each request. What holds: a HEAD never spent a pull, a platform manifest GET did, and the remaining number is the one to plan with.

### Over the limit

"When you issue a pull and you are over the limit, Docker Hub returns a `429` response code with the following body when the manifest is requested" (from the docs):

> You have reached your pull rate limit. You may increase the limit by authenticating and upgrading: https://www.docker.com/increase-rate-limits

A separate **abuse rate limit** applies to every request to Docker Hub, "in the order of thousands of requests per minute"; "The abuse limit returns a simple `429 Too Many Requests` response. The pull limit returns a longer error message that includes a link to documentation" (from the docs).

The fixes, in order: log in, so pulls count against your account instead of a shared address; stop pulling what you already have (`docker run` pulls only what is missing, while `docker pull` and `--pull always` ask again); and put a cache in front of Docker Hub, like your sandbox's mirror.

```quiz
id: what-counts
question: "Which of these requests to Docker Hub is a pull, by the docs' rules?"
options:
  - text: "GET /v2/library/nginx/manifests/sha256:… for the linux/amd64 manifest"
    correct: true
  - text: "HEAD /v2/library/nginx/manifests/latest"
    why: "A HEAD is a version check. It is how you read the limit without spending it."
  - text: "GET /v2/library/nginx/blobs/sha256:…"
    why: "Blob requests are redirected to storage and carry no rate-limit headers. The manifest GET before them was the pull."
  - text: "The request to auth.docker.io for a token"
    why: "Tokens are free."
explain: "A pull is a manifest GET. The index and HEAD requests are version checks."
```

```quiz
id: anonymous-push-scope
question: "You request an anonymous token with `scope=repository:library/alpine:pull,push`. What do you get?"
options:
  - An error, because anonymous users can't ask for push
  - text: "A token whose `access` grants only `pull`"
    correct: true
  - A token that grants both, and the registry refuses the push later
  - A token with no access at all
explain: "The token server grants the part of the scope you're allowed and leaves out the rest."
```

## Practice

```exercise
id: hub-remaining
title: How many pulls are left?
prompt: |
  Write `~/lab/reg/hub-remaining.sh`, which prints how many anonymous pulls this address has left on Docker Hub, as one line such as `remaining: 92`. Checking must not spend a pull.
file: /home/learner/lab/reg/hub-remaining.sh
lang: shell
starter: |
  #!/bin/sh
  # prints how many anonymous Docker Hub pulls this address has left
  repo=ratelimitpreview/test
lint:
  - name: Asks auth.docker.io for a token
    match: auth\.docker\.io/token
  - name: Uses a HEAD request, which is not counted
    match: (curl[^\n]*\s(-[a-zA-Z]*I[a-zA-Z]*|--head)\b|-X\s*HEAD)
checks:
  - name: The script prints the remaining pulls
    run: sh /home/learner/lab/reg/hub-remaining.sh
    match: 'remaining: \d+'
setup: mkdir -p /home/learner/lab/reg
solution: |
  #!/bin/sh
  # prints how many anonymous Docker Hub pulls this address has left
  repo=ratelimitpreview/test
  token=$(curl -s "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" | jq -r .token)
  curl -sI -H "Authorization: Bearer $token" "https://registry-1.docker.io/v2/$repo/manifests/latest" |
    tr -d '\r' | awk -F': ' 'tolower($1) == "ratelimit-remaining" { split($2, v, ";"); print "remaining: " v[1] }'
```

```exercise
id: hub-digest
title: Does the tag exist, and what is it now?
prompt: |
  Write `~/lab/reg/hub-digest.sh`, which prints the current digest of `library/alpine:3.22` on Docker Hub, as one line such as `sha256:5291…`, without spending a pull.
file: /home/learner/lab/reg/hub-digest.sh
lang: shell
starter: |
  #!/bin/sh
  # prints the digest of library/alpine:3.22 on Docker Hub, without a pull
  repo=library/alpine
  tag=3.22
lint:
  - name: Asks auth.docker.io for a token
    match: auth\.docker\.io/token
  - name: Uses a HEAD request, which is not counted
    match: (curl[^\n]*\s(-[a-zA-Z]*I[a-zA-Z]*|--head)\b|-X\s*HEAD)
checks:
  - name: The script prints one digest
    run: sh /home/learner/lab/reg/hub-digest.sh
    match: 'sha256:[0-9a-f]{64}'
setup: mkdir -p /home/learner/lab/reg
solution: |
  #!/bin/sh
  # prints the digest of library/alpine:3.22 on Docker Hub, without a pull
  repo=library/alpine
  tag=3.22
  token=$(curl -s "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$repo:pull" | jq -r .token)
  curl -sI -H "Authorization: Bearer $token" "https://registry-1.docker.io/v2/$repo/manifests/$tag" |
    tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" { print $2 }'
```

```task
id: hub-token-login
title: What a login actually stores
goal: |
  Logging in to Docker Hub needs an account, so this is the same mechanics against a stand-in on
  `localhost:5100` that really demands a password. In `~/lab/hublogin`:

  - log in as `labuser` with the password `labpass`, passing it on **standard input**
  - decode what the client stored for that registry, and write the decoded line to `decoded.txt`
  - try once more with a wrong password, and save what the daemon answers to `refused.txt`
  - `docker logout localhost:5100` when you are done

  With a Docker Hub account the command is the same shape - `docker login -u YOUR_USERNAME
  --password-stdin` with a personal access token on standard input - and the entry lands under
  `https://index.docker.io/v1/` rather than a host and port.
setup: |
  mkdir -p /home/learner/lab/hublogin
  printf '%s\n' 'labuser:$2y$05$jNgPA8ynDtWGnswPvW3DU.mZenZRiNhgj4jp0Ere.QLoh5cjCtuz.' > /home/learner/lab/hublogin/htpasswd
  docker rm -f -v hublogin-reg >/dev/null 2>&1
  docker run -d --name hublogin-reg -p 5100:5000 -v /home/learner/lab/hublogin:/auth \
    -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab \
    -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
  i=0
  while [ $i -lt 30 ]; do
    [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:5100/v2/ 2>/dev/null)" = "401" ] && break
    i=$((i+1)); sleep 1
  done
  curl -s -o /dev/null -w 'the stand-in answers /v2/ with %{http_code}\n' http://localhost:5100/v2/
hints:
  - "`echo labpass | docker login localhost:5100 -u labuser --password-stdin`"
  - "`jq -r '.auths[\"localhost:5100\"].auth' ~/.docker/config.json | base64 -d`"
checks:
  - name: decoded.txt holds the credential in the clear
    run: grep -qxF 'labuser:labpass' /home/learner/lab/hublogin/decoded.txt && echo clear
    expect: clear
  - name: refused.txt records the registry turning a wrong password away
    run: grep -qE '401 Unauthorized' /home/learner/lab/hublogin/refused.txt && echo refused
    expect: refused
  - name: logout removed the entry
    run: '[ "$(jq -r ''.auths | has("localhost:5100")'' /home/learner/.docker/config.json 2>/dev/null)" != "true" ] && echo gone'
    expect: gone
solution: |
  cd /home/learner/lab/hublogin
  echo labpass | docker login localhost:5100 -u labuser --password-stdin
  printf '%s\n' "$(jq -r '.auths["localhost:5100"].auth' /home/learner/.docker/config.json | base64 -d)" > decoded.txt
  cat decoded.txt
  echo wrongpass | docker login localhost:5100 -u labuser --password-stdin > refused.txt 2>&1 || true
  cat refused.txt
  docker logout localhost:5100
  cd /home/learner
```

```mistakes Common mistakes
- **Logging in with your password in scripts.** It fails once two-factor authentication is on, and can't be revoked alone. Use a token.
- **`docker login -p TOKEN`.** The token shows in the process list and stays in shell history; use `--password-stdin`.
- **Treating `config.json` as safe storage.** Its `auth` is base64. Configure a credential helper.
- **Checking the limit with GET.** It can spend a pull; use HEAD.
- **Trusting the window in the docs over the header.** `ratelimit-limit` says what is applied to you.
- **Anonymous pulls from CI runners that share an address.** They share one limit. Log in, or pull through a cache.
- **Reading `docker search` with `--limit` and a filter as a full count.** The filter runs on the limited results.
```
