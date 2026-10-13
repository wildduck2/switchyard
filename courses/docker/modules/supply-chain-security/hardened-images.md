---
id: hardened-images
title: Docker Hardened Images
summary: "Docker Hardened Images are minimal base images that Docker builds, signs and keeps patched, with an SBOM, SLSA provenance and VEX statements for every image. Read what one contains from its public definition, pick a runtime or dev variant, move a Dockerfile onto a runtime with no shell that runs as nonroot, verify Docker's signed VEX with its public key, and scan images built on a hardened base so that its VEX applies."
minutes: 21
objectives:
  - Tell runtime, dev and other DHI variants apart, and read what an image contains from its definition
  - Move a Dockerfile onto a runtime image with no shell that runs as nonroot
  - Verify Docker's signed attestations and VEX documents with its public key
  - Build and scan images on a hardened base so that the base's VEX applies
  - Find your way around the `docker dhi` plugin, from the catalog's `--fips` and `--stig` filters to mirroring with `--dependencies`
sources:
  - title: Docker Hardened Images
    url: https://docs.docker.com/dhi/
  - title: "Migrate to Docker Hardened Images: checklist"
    url: https://docs.docker.com/dhi/migration/checklist/
  - title: Verify a Docker Hardened Image
    url: https://docs.docker.com/dhi/how-to/verify/
resources:
  - title: "DHI catalog definitions"
    url: https://github.com/docker-hardened-images/catalog
    kind: reference
    note: "The YAML each image is built from: packages, user, environment and tags."
  - title: "DHI advisories"
    url: https://github.com/docker-hardened-images/advisories
    kind: reference
    note: "Docker's signed VEX statements for every image and package, readable without an account."
  - title: "Scan a Docker Hardened Image"
    url: https://docs.docker.com/dhi/how-to/scan/
    kind: docs
    note: "Scout, Trivy and Grype with DHI's VEX, and scanning images built on one."
---

## What they are

A Docker Hardened Image (DHI) is a base image that Docker builds from its own package repositories, strips down to what an application needs at runtime, and rebuilds when a fix lands. Each comes with a signed SBOM, SLSA Build Level 3 provenance and VEX statements, the three attestation kinds from the earlier lessons in this module.

- **DHI Community** is free and open source under Apache 2.0. The images are at `dhi.io/<name>:<tag>`, and pulling needs a Docker account: `docker login dhi.io`. Without one, the registry answers `401 Unauthorized`.
- **DHI Select and Enterprise** add fixes within a service-level agreement, FIPS and STIG variants, extended support for end-of-life versions, and customized images. Their images are mirrored into your organization's namespace on Docker Hub and pulled from there.

The images are used like any other: `FROM dhi.io/python:3.13`, `docker run dhi.io/python:3.13 python -c 'print(1)'`.

## What is in one

Every image is built from a definition in the public [catalog repository](https://github.com/docker-hardened-images/catalog), which you can read without an account. This is most of `image/static/debian-13/static.yaml`, the image for static binaries:

```yaml
# syntax=dhi.io/build:2-debian13
image: dhi.io/static
variant: runtime
tags: ["20250419", 20250419-debian, 20250419-debian13]
contents:
  packages:
    - '!libc6'
    - '!dpkg'
    - '!openssl'
    # … 47 more that must stay out
    - base-files
    - ca-certificates=20250419+dhi2
    - tzdata
accounts:
  run-as: nonroot
  users:
    - name: nonroot
      uid: 65532
environment:
  SSL_CERT_FILE: /etc/ssl/certs/ca-certificates.crt
```

The first line names a BuildKit frontend, as `# syntax=docker/dockerfile:1` does in [[writing-dockerfiles]], and this one turns the YAML into an image. Three packages go in; the `!` entries keep out packages that something might pull in, a C library and `dpkg` among them. The image runs as `nonroot`, UID 65532.

Most repositories have several variants, told apart by the end of the tag:

| Tag | Contains | Runs as |
| --- | --- | --- |
| `3.13`, `3.13-debian13`, `3.13-alpine3.23` | the runtime: Python, pip and their libraries; no shell, no `apt` or `apk` | nonroot (65532) |
| `3.13-dev` | adds `apt` or `apk`, `bash`, compilers, `git` and `make`, for build stages | root |
| `3.13-sfw-dev` | a dev variant with Socket Firewall, which blocks known malicious packages while `pip` or `npm` installs | root |
| `-fips`, `-compat` | FIPS-validated cryptography (Select and Enterprise); extra tools some Helm charts expect | |

"No shell" holds for most runtime images, not all: `dhi.io/golang:1.27`, the runtime variant, includes `bash`, `coreutils` and `findutils`. The definition, or `docker run --rm --entrypoint sh IMAGE`, tells you.

## Moving onto one

A runtime image changes what the last stage of a Dockerfile can do. The migration checklist, condensed:

| Before | With a hardened runtime |
| --- | --- |
| `RUN apt-get install …` or `RUN pip install …` in the final stage | install in a `-dev` stage, then `COPY --from` the results |
| `CMD app --flag`, shell form, or an entrypoint script | exec form, `CMD ["app", "--flag"]`: there is no `/bin/sh` to run a string |
| runs as root | runs as UID 65532: whatever it writes to needs that owner, `COPY --chown=65532:65532` |
| listens on port 80 | listen on 1025 or above. Docker lets any user bind low ports in a container, but Kubernetes, by default, does not |
| installs `ca-certificates` | already there |

A Go service, built in the dev variant and run on `static`:

```dockerfile
FROM dhi.io/golang:1.27-alpine3.23-dev AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -o /out/hello .

FROM dhi.io/static:20260909-alpine3.23
COPY --from=build /out/hello /usr/local/bin/hello
ENTRYPOINT ["/usr/local/bin/hello"]
```

With no shell inside, `docker exec -it web sh` has nothing to start. Debug from outside instead, as [[debugging]] showed: `docker debug web` in Docker Desktop, or a tools container in the same namespaces, `docker run --rm -it --pid container:web --network container:web busybox`.

```quiz
id: pip-in-runtime
question: "A Dockerfile's final stage is `FROM dhi.io/python:3.13` followed by `RUN pip install -r requirements.txt`, and the build fails with `exec: \"/bin/sh\": stat /bin/sh: no such file or directory`. What is the fix?"
options:
  - "Switch the final stage to `dhi.io/python:3.13-dev`"
  - "Add `USER root` before the RUN"
  - text: "Install into a virtual environment in a `-dev` build stage, and copy it into the runtime stage"
    correct: true
  - "Add `SHELL [\"/bin/bash\", \"-c\"]` before the RUN"
explain: "The shell is missing, not permission: `USER root` changes nothing, and a new `SHELL` points at a bash that is not there. A `-dev` final stage would build, but ships root, a shell and compilers. Build the environment where the tools are and copy only the result."
```

## Checking Docker's signatures

The attestations are stored in `registry.scout.docker.com`, next to the images rather than in them, and signed with Docker's key, published at `https://registry.scout.docker.com/keyring/dhi/latest.pub`. With a login, Scout lists and verifies them:

```sh
docker scout attest list dhi.io/python:3.13
docker scout attest get --verify \
    --predicate-type https://openvex.dev/ns/v0.2.0 dhi.io/python:3.13
```

`--verify` also prints the equivalent `cosign verify` command. If the image is also in the local image store, name it `registry://dhi.io/python:3.13`, so that Scout asks the registry. cosign needs `--insecure-ignore-tlog=true`, and Scout `--skip-tlog`, for attestations Docker left out of Rekor because they would show an organization's namespace publicly; the signature is still checked against Docker's key.

The VEX statements are also public, in the [advisories repository](https://github.com/docker-hardened-images/advisories), one document per image with a Sigstore bundle beside it:

```console runnable
$ B=https://raw.githubusercontent.com/docker-hardened-images/advisories/main/pkg/oci/dhi.io/static
$ curl -fsSLO $B/dhi-static.vex.json
$ curl -fsSLO $B/dhi-static.vex.json.sig
$ curl -fsSL -o dhi.pub https://registry.scout.docker.com/keyring/dhi/latest.pub
$ cosign verify-blob --key dhi.pub \
    --bundle dhi-static.vex.json.sig dhi-static.vex.json
Verified OK
```

The `.sig` file is a bundle, not a bare signature: `--signature` fails with `Invalid IEEE_P1363 encoded bytes`. The bundle carries a Rekor entry, so this check needs no flag to skip the log. Change one byte of the document and it fails: `invalid signature when validating ASN.1 encoded signature`.

On September 28, 2026 the static image's document held 81 statements, 79 `not_affected` and 2 `under_investigation`. Most `not_affected` statements say `inline_mitigations_already_exist`, and their impact statements explain why: the fix is in Docker's package build although the version a scanner compares says otherwise.

```text
Upstream fix for AT_SECURE $ORIGIN rpath TOCTOU in ld.so (BZ #34360, GLIBC-SA-2026-0022)
backported into this DHI glibc rebuild
```

The statements name their products in several forms, `pkg:oci/dhi.io%2Fstatic`, `pkg:docker/dhi/static` and `pkg:oci/static?repository_url=dhi.io` among them, so that scanners match them whichever form of package URL they use.

## Scanning images built on one

A scanner that ignores the VEX reports every CVE that Docker has already triaged, and a hardened base looks no better than any other.

- **Docker Scout** applies DHI's VEX by itself. For an image of your own built `FROM` a DHI, it finds the base through the provenance, so build with `--provenance=mode=max --sbom=true`. Without them Scout cannot tell what the base was, and reports its triaged CVEs as yours.
- **Trivy** reads the advisories repository as a VEX repository: add it to `~/.trivy/vex/repository.yaml`, run `trivy vex repo download`, and scan with `--vex repo`. Or export one image's statements with `docker scout vex get IMAGE --output vex.json` and pass `--vex vex.json`, as in Scanning and triage.
- **Your own layers** get your own VEX, which Scout applies next to Docker's: `docker scout attestation add --file vex.json --predicate-type https://openvex.dev/ns/v0.2.0 IMAGE`.

```quiz
id: child-image-vex
question: "Your image is built `FROM dhi.io/node:24` with a plain `docker build --push`, and `docker scout cves` reports CVEs that DHI's VEX marks `not_affected`. Why?"
options:
  - "DHI's VEX statements only apply to the image itself, never to images built on it"
  - text: "Without max-mode provenance, Scout cannot tell that the base is a DHI, so it does not apply the base's VEX"
    correct: true
  - "Scout needs `--ignore-base` to read VEX"
  - "The VEX statements expire when an image is rebuilt"
explain: "Build with `--provenance=mode=max --sbom=true`. Scout follows the provenance to the base image and applies its VEX to the base's layers, and your own VEX to yours."
```

```quiz
id: skip-tlog
question: "Verifying a DHI attestation with cosign needs `--insecure-ignore-tlog=true`. What is still checked?"
options:
  - "Nothing: the flag turns verification off"
  - text: "That Docker's published key signed the attestation; only the lookup in the public transparency log is skipped"
    correct: true
  - "Only that the attestation is valid JSON"
  - "That the attestation is in Rekor, but not its signature"
explain: "Some DHI attestations would reveal a customer's namespace in Rekor, so Docker does not log them. The signature and key are verified either way."
```

```command
id: verify-vex-blob
question: "Verify `dhi-static.vex.json` against Docker's key in `dhi.pub`, using the Sigstore bundle `dhi-static.vex.json.sig`."
accept:
  - cosign verify-blob --key dhi.pub --bundle dhi-static.vex.json.sig dhi-static.vex.json
  - cosign verify-blob --bundle dhi-static.vex.json.sig --key dhi.pub dhi-static.vex.json
pattern: '^cosign verify-blob(?=.* --key(=| )dhi\.pub( |$))(?=.* --bundle(=| )dhi-static\.vex\.json\.sig( |$))( (--key(=| )dhi\.pub|--bundle(=| )dhi-static\.vex\.json\.sig))+ dhi-static\.vex\.json$'
```

## The `dhi` CLI

Everything above works on a DHI the way it works on any image: `docker pull`, a `FROM` line,
`cosign`. Administering the images themselves - browsing the catalog, mirroring them into an
organization, customizing them - is a separate CLI plugin, `docker dhi`, which Docker Desktop
installs:

```console runnable
$ docker dhi --version
dhi version v0.0.5
$ docker dhi --help
Usage:  docker dhi [OPTIONS] COMMAND

command-line interface for administering Docker Hardened Images.
It provides commands to browse the DHI catalog, mirror images into your organisations and manage customizations.

Options:
  -v, --version   version for dhi

Management Commands:
  attestation   View attestations for Docker Hardened Images
  auth          Authenticate with Docker Hub
  catalog       Browse the Docker Hardened Images catalog
  customization Manage Docker Hardened Images customizations
  mirror        Mirror Docker Hardened Images to your organization
```

Every one of those needs an organization with a DHI subscription, so what follows is read from the
plugin's own help rather than run - but the shape of the tool is worth knowing, because it explains
where the images in the sections above come from in a company that uses them.

- **`catalog`** has `get` and `list`. Its `list` is the one with filters worth remembering:

  ```console runnable
  $ docker dhi catalog list --help
  Usage:  docker dhi catalog list

  List all available Docker Hardened Images and Helm charts in the catalog

  Options:
    -f, --filter string   Filter by name (case-insensitive substring match)
        --fips            Filter to FIPS compliant images (use --fips=false
                          to exclude)
        --json            Output in JSON format
        --org string      Docker Hub organization (overrides config)
        --stig            Filter to STIG certified images (use --stig=false
                          to exclude)
        --type string     Filter by type (image, helm, chart, or helm-chart)
  ```

  `--fips` and `--stig` are the two compliance filters - FIPS 140 validated cryptography and a
  STIG-hardened configuration - and each takes `=false` to invert, so one flag covers "only these"
  and "none of these". `--type` is a reminder that the catalog carries Helm charts as well as
  images.

- **`mirror`** has `list`, `start` and `stop`, and `start` is where an image enters an
  organization's own registry. Its help spells out the mapping syntax and one flag:

  ```console runnable
  $ docker dhi mirror start --help
  Repository mappings are specified as arguments. The following formats are supported:

    source                  Only the source repository; destination is auto-generated as
                            <org>/dhi-<source-name>
    source,destination      Source and destination; the destination namespace is filled from config if omitted
    ns/source,ns/dest       Fully qualified source and destination

  The source namespace defaults to "dhi" when not specified.
  The destination namespace defaults to the configured organization (--org or config).

  Options:
    -d, --dependencies   Mirrors any existing dependencies
        --json           Output in JSON format
  ```

  `-d, --dependencies` matters for the `-dev` variants: a runtime image mirrored on its own is of
  little use to anyone building on it if the matching `-dev` image was left behind.

- **`customization`** has `prepare`, `create`, `edit`, `get`, `list` and `delete`, in that working
  order - `prepare` writes a YAML file from a DHI base tag, `create` turns it into a customization.
  This is the supported way to add a package to a hardened image rather than installing one in a
  `RUN` layer, which the mistakes below warn against.
- **`attestation`** has `get`, `list` and `sbom`, where `sbom` prints the SPDX document. The
  `cosign` work above is the same evidence reached without the plugin.
- **`auth`** has only `apk` and `deb`: credentials for DHI's own Alpine and Debian package
  repositories, which is what lets a `-dev` stage install packages from Docker's mirrors.

Two details to carry away from the help itself. `--org` appears on 22 of the plugin's 26 commands,
always as "Docker Hub organization (overrides config)", so the organization is normally configured
once and named per command only to override it. And the examples in `mirror start --help` are
written as `dhictl mirror start --org myorg ...` - the plugin's standalone binary name showing
through, the same way `docker buildx`'s help refers to `buildx`.

```mistakes
- **Installing packages in the runtime stage.** Install in a `-dev` stage and copy what the app needs.
- **Shipping the `-dev` variant.** It brings back root, a shell, compilers and a package manager.
- **Shell-form `CMD` and entrypoint scripts.** There is no shell to run them.
- **Assuming every runtime has no shell.** Read the definition; the Go runtime has bash.
- **Building on a DHI without max provenance.** Scout cannot apply the base's VEX to your image.
- **Scanning without the VEX.** A scanner that ignores it reports what Docker has already triaged.
```

## Practice

```exercise
id: static-runtime
title: Onto a static runtime
prompt: |
  The service in `~/lab/dhi/app` is a Go web server that answers with the UID it runs as, on the address in `-addr`, `:8080` by default. Its Dockerfile builds and runs it in one `golang` image, as root, on port 80.

  DHI images need a login, so two local images stand in for them:

  - `golang:1.27-alpine`, the Docker Official Image, for `dhi.io/golang:1.27-alpine3.23-dev`
  - `lab/static`, which the button below builds to match `dhi.io/static`: CA certificates and time zones, the user `nonroot` with UID 65532, no shell

  Rewrite the Dockerfile into two stages, building in the first and running on `lab/static` in the second, listening on 8080. The checker builds it as `lab/hello:check`.
file: /home/learner/lab/dhi/app/Dockerfile
lang: dockerfile
starter: |
  FROM golang:1.27-alpine
  RUN apk add --no-cache ca-certificates
  WORKDIR /src
  COPY . .
  RUN go build -o /usr/local/bin/hello .
  EXPOSE 80
  CMD hello -addr :80
lint:
  - name: The final stage is built on lab/static
    match: '^FROM\s+lab/static(:\S+)?\s*$'
setup: |
  mkdir -p /home/learner/lab/dhi/app /home/learner/lab/dhi/static && cd /home/learner/lab/dhi/app
  [ -f main.go ] || cat > main.go <<'EOF'
  package main

  import (
  	"flag"
  	"fmt"
  	"log"
  	"net/http"
  	"os"
  )

  func main() {
  	addr := flag.String("addr", ":8080", "address to listen on")
  	flag.Parse()
  	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
  		fmt.Fprintf(w, "hello from uid %d\n", os.Getuid())
  	})
  	log.Fatal(http.ListenAndServe(*addr, nil))
  }
  EOF
  [ -f go.mod ] || printf 'module example.com/hello\n\ngo 1.27\n' > go.mod
  cd /home/learner/lab/dhi/static
  cat > Dockerfile <<'EOF'
  # a stand-in for dhi.io/static: CA certificates, time zones and a nonroot user, nothing else
  FROM alpine:3.22 AS files
  RUN apk add --no-cache ca-certificates tzdata && \
      mkdir -p /out/etc/ssl/certs /out/usr/share /out/home/nonroot /out/tmp && \
      cp /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/ && \
      cp -r /usr/share/zoneinfo /out/usr/share/ && \
      printf 'root:x:0:0:root:/root:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin\n' > /out/etc/passwd && \
      printf 'root:x:0:\nnonroot:x:65532:\n' > /out/etc/group && \
      chown 65532:65532 /out/home/nonroot && chmod 1777 /out/tmp
  FROM scratch
  COPY --from=files /out/ /
  ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  USER 65532:65532
  EOF
  docker image inspect lab/static >/dev/null 2>&1 || docker build -q -t lab/static . >/dev/null
  docker pull -q golang:1.27-alpine >/dev/null
before: |
  mkdir -p /home/learner/lab/dhi/app /home/learner/lab/dhi/static && cd /home/learner/lab/dhi/app
  [ -f main.go ] || cat > main.go <<'EOF'
  package main

  import (
  	"flag"
  	"fmt"
  	"log"
  	"net/http"
  	"os"
  )

  func main() {
  	addr := flag.String("addr", ":8080", "address to listen on")
  	flag.Parse()
  	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
  		fmt.Fprintf(w, "hello from uid %d\n", os.Getuid())
  	})
  	log.Fatal(http.ListenAndServe(*addr, nil))
  }
  EOF
  [ -f go.mod ] || printf 'module example.com/hello\n\ngo 1.27\n' > go.mod
  cd /home/learner/lab/dhi/static
  cat > Dockerfile <<'EOF'
  # a stand-in for dhi.io/static: CA certificates, time zones and a nonroot user, nothing else
  FROM alpine:3.22 AS files
  RUN apk add --no-cache ca-certificates tzdata && \
      mkdir -p /out/etc/ssl/certs /out/usr/share /out/home/nonroot /out/tmp && \
      cp /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/ && \
      cp -r /usr/share/zoneinfo /out/usr/share/ && \
      printf 'root:x:0:0:root:/root:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin\n' > /out/etc/passwd && \
      printf 'root:x:0:\nnonroot:x:65532:\n' > /out/etc/group && \
      chown 65532:65532 /out/home/nonroot && chmod 1777 /out/tmp
  FROM scratch
  COPY --from=files /out/ /
  ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  USER 65532:65532
  EOF
  docker image inspect lab/static >/dev/null 2>&1 || docker build -q -t lab/static . >/dev/null
  docker rm -f -v hello-check >/dev/null 2>&1
  docker build -q -t lab/hello:check /home/learner/lab/dhi/app >/dev/null
checks:
  - name: The image has no shell
    run: docker run --rm --entrypoint /bin/sh lab/hello:check -c true >/dev/null 2>&1 && echo "has a shell" || echo "no shell"
    expect: no shell
  - name: It is lab/static with the program on top
    run: s=$(docker image inspect -f '{{json .RootFS.Layers}}' lab/static | tr -d ']'); docker image inspect -f '{{json .RootFS.Layers}}' lab/hello:check | grep -qF "$s" && echo "built on lab/static"
    expect: built on lab/static
  - name: It answers on 8080, as UID 65532
    run: docker rm -f -v hello-check >/dev/null 2>&1; docker run -d --name hello-check -p 127.0.0.1:18080:8080 lab/hello:check >/dev/null && for i in 1 2 3 4 5 6 7 8 9 10; do curl -fs localhost:18080/ && break; sleep 0.5; done; docker rm -f -v hello-check >/dev/null 2>&1
    expect: hello from uid 65532
  - name: It is under 20 MB
    run: '[ "$(docker image inspect -f "{{.Size}}" lab/hello:check)" -lt 20000000 ] && echo small || docker image inspect -f "{{.Size}}" lab/hello:check'
    expect: small
solution: |
  # stands in for dhi.io/golang:1.27-alpine3.23-dev
  FROM golang:1.27-alpine AS build
  WORKDIR /src
  COPY . .
  RUN CGO_ENABLED=0 go build -o /out/hello .

  # stands in for dhi.io/static:20260909-alpine3.23
  FROM lab/static
  COPY --from=build /out/hello /usr/local/bin/hello
  EXPOSE 8080
  ENTRYPOINT ["/usr/local/bin/hello"]
```

```task
id: dhi-vex
title: What Docker is still investigating
goal: |
  Without an account, in `~/lab/dhi`:

  - download Docker's DHI public key as `dhi.pub`, and the static image's VEX document with its bundle, `dhi-static.vex.json` and `dhi-static.vex.json.sig`, from the advisories repository
  - verify the document with cosign
  - write the IDs of the vulnerabilities it marks `under_investigation` to `investigating.txt`, one per line
setup: |
  mkdir -p /home/learner/lab/dhi
hints:
  - "The files are under `https://raw.githubusercontent.com/docker-hardened-images/advisories/main/pkg/oci/dhi.io/static/`."
  - "`jq -r '.statements[] | select(.status == \"under_investigation\") | .vulnerability.name'`"
checks:
  - name: dhi.pub is Docker's DHI key
    run: curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors https://registry.scout.docker.com/keyring/dhi/latest.pub | cmp -s - /home/learner/lab/dhi/dhi.pub && echo docker
    expect: docker
  - name: The document verifies with it
    run: cosign verify-blob --key /home/learner/lab/dhi/dhi.pub --bundle /home/learner/lab/dhi/dhi-static.vex.json.sig /home/learner/lab/dhi/dhi-static.vex.json >/dev/null 2>&1 && echo verified
    expect: verified
  - name: investigating.txt lists the statements under investigation
    run: cd /home/learner/lab/dhi && [ -f investigating.txt ] && [ "$(sort -u investigating.txt)" = "$(jq -r '.statements[] | select(.status == "under_investigation") | .vulnerability.name' dhi-static.vex.json | sort -u)" ] && echo matches
    expect: matches
solution: |
  cd /home/learner/lab/dhi
  curl -fsSL --retry 5 --retry-delay 2 --retry-all-errors -o dhi.pub https://registry.scout.docker.com/keyring/dhi/latest.pub
  B=https://raw.githubusercontent.com/docker-hardened-images/advisories/main/pkg/oci/dhi.io/static
  curl -fsSLO --retry 5 --retry-delay 2 --retry-all-errors $B/dhi-static.vex.json
  curl -fsSLO --retry 5 --retry-delay 2 --retry-all-errors $B/dhi-static.vex.json.sig
  cosign verify-blob --key dhi.pub --bundle dhi-static.vex.json.sig dhi-static.vex.json
  jq -r '.statements[] | select(.status == "under_investigation") | .vulnerability.name' dhi-static.vex.json | sort -u > investigating.txt
  cat investigating.txt
  cd /home/learner
```

```task
id: dhi-first-pull
title: An image with no shell to start
goal: |
  `dhi.io` needs an account, so the subject is `lab/static`, the stand-in for `dhi.io/static`
  that the exercise above builds. In `~/lab/dhi`:

  - write the user the image runs as, from `docker image inspect`, to `user.txt`
  - try to start a shell in it **two ways**, as the bare name `sh` and as the absolute path
    `/bin/sh`, and save both failures to `noshell.txt`

  The two messages differ, and the difference is worth seeing: one is a `$PATH` lookup that found
  nothing, the other is a path that does not exist. Both are the image having no shell, reported
  by whichever step looked first.

  With a Docker account the same probes work on the real thing: `docker login dhi.io`, pull
  `dhi.io/python:3.13`, and `docker run --rm --entrypoint sh dhi.io/python:3.13` has no shell to
  start either.
setup: |
  mkdir -p /home/learner/lab/dhi/static && cd /home/learner/lab/dhi/static
  cat > Dockerfile <<'DF'
  # a stand-in for dhi.io/static: CA certificates, time zones and a nonroot user, nothing else
  FROM alpine:3.22 AS files
  RUN apk add --no-cache ca-certificates tzdata && \
      mkdir -p /out/etc/ssl/certs /out/usr/share /out/home/nonroot /out/tmp && \
      cp /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/ && \
      cp -r /usr/share/zoneinfo /out/usr/share/ && \
      printf 'root:x:0:0:root:/root:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin\n' > /out/etc/passwd && \
      printf 'root:x:0:\nnonroot:x:65532:\n' > /out/etc/group && \
      chown 65532:65532 /out/home/nonroot && chmod 1777 /out/tmp
  FROM scratch
  COPY --from=files /out/ /
  ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  USER 65532:65532
  DF
  docker image inspect lab/static >/dev/null 2>&1 || docker build -q -t lab/static . >/dev/null
  docker image inspect -f 'lab/static runs as {{.Config.User}}' lab/static
hints:
  - "`docker image inspect -f '{{.Config.User}}' lab/static`"
  - "`docker run --rm --entrypoint sh lab/static` and `docker run --rm lab/static /bin/sh`, keeping stderr."
checks:
  - name: user.txt names the user the image declares
    run: u=$(docker image inspect -f '{{.Config.User}}' lab/static 2>/dev/null) && [ -n "$u" ] && [ "$(cat /home/learner/lab/dhi/user.txt)" = "$u" ] && echo matches
    expect: matches
  - name: noshell.txt records the PATH lookup that found nothing
    run: grep -qF 'executable file not found in $PATH' /home/learner/lab/dhi/noshell.txt && echo found
    expect: found
  - name: noshell.txt records the absolute path that does not exist
    run: "grep -qE 'stat /bin/sh: no such file or directory' /home/learner/lab/dhi/noshell.txt && echo found"
    expect: found
  - name: the image really has no shell
    run: docker run --rm --entrypoint sh lab/static -c true >/dev/null 2>&1; [ $? -eq 127 ] && echo noshell
    expect: noshell
solution: |
  cd /home/learner/lab/dhi
  docker image inspect -f '{{.Config.User}}' lab/static > user.txt
  cat user.txt
  : > noshell.txt
  docker run --rm --entrypoint sh lab/static -c 'echo hi' >> noshell.txt 2>&1 || true
  docker run --rm lab/static /bin/sh -c 'echo hi' >> noshell.txt 2>&1 || true
  cat noshell.txt
  cd /home/learner
```
