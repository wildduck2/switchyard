---
id: run-a-registry
title: Running a registry
summary: "Run CNCF Distribution, the registry in `registry:3`, the way a server should be run. Read its entrypoint and default configuration line by line, its start-up log, and its access log. Change it with a file or with REGISTRY_ variables (which follow Go field names, so `health.file` is `FILECHECKERS`), and see what a typo, a bad value and a partial file do. Decode the upload state the HTTP secret signs, read the storage tree link by link, back it up and restore it, and use the health checks and Prometheus metrics, including a file that takes the registry out of rotation."
minutes: 32
objectives:
  - Read the registry:3 entrypoint, default configuration and start-up log, and explain each line
  - Configure the registry with a file of your own and with REGISTRY_ environment variables, and recognize an ignored variable, a bad value and a missing section
  - Explain what the HTTP secret signs and why registries behind a load balancer must share it
  - Read the storage layout of tags, link files and blobs, and back a registry up and restore it
  - Read the health endpoint and the request metrics, and take a registry out of rotation with a file check
sources:
  - title: "Distribution: configuring a registry"
    url: https://distribution.github.io/distribution/about/configuration/
  - title: "Distribution: deploying a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
  - title: "Distribution: storage drivers"
    url: https://distribution.github.io/distribution/storage-drivers/
resources:
  - title: The configuration parser
    url: https://github.com/distribution/distribution/blob/v3.1.2/configuration/parser.go
    kind: reference
    note: "How REGISTRY_ variables are matched to Go field names."
  - title: registry on Docker Hub
    url: https://hub.docker.com/_/registry
    kind: reference
    note: "The Docker Official Image, and its tags."
  - title: CNCF Distribution
    url: https://github.com/distribution/distribution
    kind: tool
    note: "The source, releases and issues of the registry."
---
## What runs in registry:3

`registry:3` is **CNCF Distribution** version 3, the reference implementation of the OCI Distribution specification: the registry you have pushed to since [[images-and-registries]]. "A registry is an instance of the `registry` image, and runs within Docker" (from the docs, *Deploy a registry server*). Start with what the image says about itself:

```console runnable
$ docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}} {{json .Config.Volumes}} {{json .Config.ExposedPorts}}' registry:3
["/entrypoint.sh"] ["/etc/distribution/config.yml"] {"/var/lib/registry":{}} {"5000/tcp":{}}
```

- **`Entrypoint`** is `/entrypoint.sh`, a shell script.
- **`Cmd`** is `/etc/distribution/config.yml`: the path of the configuration file, passed to the script as its only argument.
- **`Volumes`** declares `/var/lib/registry`, where it keeps every image. A container run without `-v` gets an anonymous volume there.
- **`ExposedPorts`** is `5000/tcp`, the registry API.

```console runnable
$ docker run --rm --entrypoint cat registry:3 /entrypoint.sh
#!/bin/sh

set -e

case "$1" in
    *.yaml|*.yml) set -- registry serve "$@" ;;
    serve|garbage-collect|help|-*) set -- registry "$@" ;;
esac

exec "$@"
```

`--entrypoint cat` replaces the script with `cat`, so the container prints the script instead of running it. It looks only at its first argument:

- A first argument ending in **`.yaml` or `.yml`** becomes `registry serve <file>`. That is the default, because `Cmd` is a `.yml` path.
- **`serve`, `garbage-collect`, `help`, or anything starting with `-`** gets `registry` put in front of it. *Deleting images and reclaiming space* runs `garbage-collect` this way.
- **Anything else** runs as it is, through `exec "$@"`. `docker run --rm -it registry:3 sh` gives you a shell.

```console runnable
$ docker run --rm registry:3 --version
registry github.com/distribution/distribution/v3 3.1.2
```

`--version` starts with `-`, so the script ran `registry --version`: Distribution **3.1.2**. Its configuration file:

```console runnable
$ docker run --rm --entrypoint cat registry:3 /etc/distribution/config.yml
version: 0.1
log:
  level: debug
  fields:
    service: registry
    environment: development
storage:
    delete:
      enabled: true
    cache:
        blobdescriptor: inmemory
    filesystem:
        rootdirectory: /var/lib/registry
    tag:
      concurrencylimit: 5
http:
    addr: :5000
    debug:
        addr: :5001
        prometheus:
            enabled: true
            path: /metrics
health:
  storagedriver:
    enabled: true
    interval: 10s
    threshold: 3
```

| Key | Value | What it does |
| --- | --- | --- |
| `version` | `0.1` | The configuration format's version. It is required, and read before the rest of the file. |
| `log.level` | `debug` | Logs every request in detail. The docs call this file "designed for development". |
| `log.fields` | `service`, `environment` | Added to every log line. |
| `storage.delete.enabled` | `true` | Allows deleting manifests and blobs through the API. The docs: "It defaults to false". |
| `storage.cache.blobdescriptor` | `inmemory` | Caches blob metadata in memory. The other choice is `redis`. |
| `storage.filesystem.rootdirectory` | `/var/lib/registry` | The **storage driver**: plain files under this directory. |
| `storage.tag.concurrencylimit` | `5` | How many tag link files are read at once when a manifest is deleted and the registry looks for the tags that point to it. |
| `http.addr` | `:5000` | The API listens on port 5000, every address. |
| `http.debug.addr` | `:5001` | A second server, for health, metrics and profiling. |
| `http.debug.prometheus` | `enabled`, `/metrics` | Prometheus metrics on the debug server. |
| `health.storagedriver` | `enabled`, `10s`, `3` | Checks the storage every 10 seconds, and reports unhealthy after 3 failures. |

## Starting it

Run it the way the docs' first example does, without a volume, and read what it logs:

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; sleep 2; docker logs registry 2>&1
time="2026-10-05T03:41:57.228706502Z" level=debug msg="using \"text\" logging formatter"
time="2026-10-05T03:41:57.230022127Z" level=warning msg="No HTTP secret provided - generated random secret. This may cause problems with uploads if multiple registries are behind a load-balancer. To provide a shared secret, fill in http.secret in the configuration file or set the REGISTRY_HTTP_SECRET environment variable." environment=development go.version=go1.26.8 instance.id=01a10a27-686c-769b-826b-37a9ebe049e0 service=registry version=3.1.2
time="2026-10-05T03:41:57.230069085Z" level=info msg="redis not configured" environment=development go.version=go1.26.8 instance.id=01a10a27-686c-769b-826b-37a9ebe049e0 service=registry version=3.1.2
time="2026-10-05T03:41:57.230099168Z" level=info msg="using inmemory blob descriptor cache" environment=development go.version=go1.26.8 instance.id=01a10a27-686c-769b-826b-37a9ebe049e0 service=registry version=3.1.2
time="2026-10-05T03:41:57.230182377Z" level=info msg="providing prometheus metrics on /metrics"
time="2026-10-05T03:41:57.230211543Z" level=info msg="Starting upload purge in 27m0s" environment=development go.version=go1.26.8 instance.id=01a10a27-686c-769b-826b-37a9ebe049e0 service=registry version=3.1.2
time="2026-10-05T03:41:57.23025846Z" level=info msg="debug server listening :5001"
time="2026-10-05T03:41:57.232623668Z" level=info msg="listening on [::]:5000" environment=development go.version=go1.26.8 instance.id=01a10a27-686c-769b-826b-37a9ebe049e0 service=registry version=3.1.2
```

Eight lines, each with a `time`, a `level` and a `msg`:

- **`using "text" logging formatter`**, at `debug`: the log format. `log.formatter` takes `text`, `json` or `logstash`, and `text` is the default.
- **`No HTTP secret provided`**, a `warning`. *The HTTP secret* below shows what the secret protects.
- **`redis not configured`**: there is no `redis` section, so nothing is shared with other registries.
- **`using inmemory blob descriptor cache`**: `storage.cache.blobdescriptor`.
- **`providing prometheus metrics on /metrics`** and **`debug server listening :5001`**: `http.debug`.
- **`Starting upload purge in 27m0s`**: **upload purging** deletes uploads that were started but never finished. "Upload purging is enabled by default", runs every `24h`, and deletes uploads older than `168h` (from the docs, `maintenance.uploadpurging`). The first pass waits a random delay, below.
- **`listening on [::]:5000`**: ready, on every address, port 5000.

The upload purge's first delay is a random number of whole minutes below 60, or 30 if no random number could be read (from the source, `registry/handlers/app.go`):

```go
		randInt, err := rand.Int(rand.Reader, new(big.Int).SetInt64(math.MaxInt64))
		if err != nil {
			log.Infof("Failed to generate random jitter: %v", err)
			// sleep 30min for failure case
			randInt = big.NewInt(30)
		}
		jitter := time.Duration(randInt.Int64()%60) * time.Minute
		log.Infof("Starting upload purge in %s", jitter)
```

The delay is drawn again each time a registry starts. Both registries in this lesson happened to draw 27 minutes.

The fields at the end of most lines come from `log.fields` (`environment=development`, `service=registry`), plus the registry's own `go.version`, `version`, and `instance.id`, a new ID each time it starts.

The docs add a note about this default configuration:

> The default configuration is designed for development. As such, the log level is set to `debug`. In addition, the registry uses OpenTelemetry for logs and trace. OpenTelemetry integration is configured using standard environment variables, and will by default attempt to export telemetry traces to an OTLP collector at `localhost:4318`. If this is not desired, telemetry can be disabled by adding `-e OTEL_TRACES_EXPORTER=none` to the `docker run` command above.

No `-v`, so Docker created an anonymous volume for the declared `/var/lib/registry`:

```console runnable
$ docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' registry
volume d4f045cfbc08ed5c0518d0d6e933ed99a1efa97a8dc64503f47766502c9204e5 /var/lib/registry
```

The volume's name is a random 64-character ID. The API answers:

```console runnable
$ curl -si localhost:5000/v2/ | tr -d '\r'; echo
HTTP/1.1 200 OK
Content-Length: 2
Content-Type: application/json
Docker-Distribution-Api-Version: registry/2.0
Date: Mon, 05 Oct 2026 03:41:59 GMT

{}
```

`200 OK`, a body of `{}`, and **`Docker-Distribution-Api-Version: registry/2.0`**, which names the version of the API it serves. *The registry HTTP API* in this module goes through every endpoint. Push an image and count the log:

```console runnable
$ docker tag busybox localhost:5000/lab/b:1; docker push -q localhost:5000/lab/b:1; docker logs registry 2>&1 | wc -l; docker logs registry 2>&1 | grep -c 'level=debug'
localhost:5000/lab/b:1

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
51
26
```

The `Info ->` lines are the push from [[images-and-registries]]: only the busybox platform in the store was pushed, so the index digest `fd7dc…` became the manifest digest `365a0…`. After one push, the log has **51** lines, **26** of them at `debug`. The lines that don't start with `time=` are the **access log**, one line per request:

```console runnable
$ docker logs registry 2>&1 | grep -v '^time=' | tail -3 | cut -c1-120
172.17.0.1 - - [05/Oct/2026:03:41:59 +0000] "PUT /v2/lab/b/blobs/uploads/01a10a27-7095-7eb2-adeb-da4ac19f0ab7?_state=oZR
172.17.0.1 - - [05/Oct/2026:03:41:59 +0000] "HEAD /v2/lab/b/manifests/1 HTTP/1.1" 404 95 "" "docker/29.8.1 go/go1.26.8 g
172.17.0.1 - - [05/Oct/2026:03:41:59 +0000] "PUT /v2/lab/b/manifests/1 HTTP/1.1" 201 0 "" "docker/29.8.1 go/go1.26.8 git
```

They are in the Apache combined log format: the client address, `- -` for the unused identity and user fields, the time, the request line, the status, the size of the body, an empty referer `""`, and the client's user agent, which starts with `docker/29.8.1`. The client address is `172.17.0.1`, the bridge's gateway, because the push came in through the published port. The three lines are the end of a push:

1. **`PUT /v2/lab/b/blobs/uploads/<id>?_state=…`** finishes an upload. `_state` is the upload's state, kept by the client between requests; *The HTTP secret* below decodes it.
2. **`HEAD /v2/lab/b/manifests/1`** answers `404`: the tag doesn't exist yet.
3. **`PUT /v2/lab/b/manifests/1`** answers `201 Created`: the tag now points to the manifest.

Now remove the container the way the docs' "Stop a local registry" does, with `docker container rm -v`:

```console runnable
$ docker volume ls -q | wc -l; docker rm -f -v registry >/dev/null; docker volume ls -q | wc -l
1
0
```

One volume before, none after. `-v` removes a container's anonymous volumes, and every image that was pushed went with it.

## Changing the configuration

There are two ways, and they combine:

- **A file of your own**, mounted over `/etc/distribution/config.yml`. It replaces the image's file completely.
- **Environment variables**, each of which overrides one key of whatever file is used.

The docs on the second (*Override specific configuration options*):

> To override a configuration option, create an environment variable named `REGISTRY_variable` where `variable` is the name of the configuration option and the `_` (underscore) represents indention levels.

`log.level` is `REGISTRY_LOG_LEVEL`, and `storage.delete.enabled` is `REGISTRY_STORAGE_DELETE_ENABLED`. Run the registry again, this time with a named volume, a restart policy, and three variables:

```console runnable
$ docker run -d --name registry -p 5000:5000 --restart unless-stopped -v registry-data:/var/lib/registry -e REGISTRY_LOG_LEVEL=info -e REGISTRY_HTTP_SECRET=lab-secret -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3 >/dev/null; sleep 2; docker logs registry 2>&1
time="2026-10-05T03:41:59.660533461Z" level=info msg="redis not configured" environment=development go.version=go1.26.8 instance.id=01a10a27-71ea-79c1-bd34-b92cb7122b45 service=registry version=3.1.2
time="2026-10-05T03:41:59.660880003Z" level=info msg="using inmemory blob descriptor cache" environment=development go.version=go1.26.8 instance.id=01a10a27-71ea-79c1-bd34-b92cb7122b45 service=registry version=3.1.2
time="2026-10-05T03:41:59.660619628Z" level=info msg="Starting upload purge in 27m0s" environment=development go.version=go1.26.8 instance.id=01a10a27-71ea-79c1-bd34-b92cb7122b45 service=registry version=3.1.2
time="2026-10-05T03:41:59.660999836Z" level=info msg="providing prometheus metrics on /metrics"
time="2026-10-05T03:41:59.661007461Z" level=info msg="debug server listening :5001"
time="2026-10-05T03:41:59.663389794Z" level=info msg="listening on [::]:5000" environment=development go.version=go1.26.8 instance.id=01a10a27-71ea-79c1-bd34-b92cb7122b45 service=registry version=3.1.2
```

Six lines. At `info`, the `debug` line about the formatter is gone, and so is the warning, because `REGISTRY_HTTP_SECRET` set `http.secret`. Push two tags, and pick the manifest uploads out of the access log, which is still written at `info`:

```console runnable
$ for t in 1 2; do docker tag busybox localhost:5000/lab/b:$t; docker push -q localhost:5000/lab/b:$t >/dev/null 2>&1; done; docker logs registry 2>&1 | grep '"PUT /v2/lab/b/manifests' | cut -d'"' -f2,3
PUT /v2/lab/b/manifests/1 HTTP/1.1" 201 0
PUT /v2/lab/b/manifests/2 HTTP/1.1" 201 0
```

Each tag is a `PUT` of the manifest, answered `201`. Now try to delete a manifest. *The registry HTTP API* explains the request: a `HEAD` reads the manifest's digest from the `Docker-Content-Digest` header, and a `DELETE` names that digest.

```console runnable
$ D=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/lab/b/manifests/1 | tr -d '\r' | awk 'tolower($1)=="docker-content-digest:" {print $2}'); echo $D; curl -s -w ' %{http_code}\n' -X DELETE localhost:5000/v2/lab/b/manifests/$D
sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
{"errors":[{"code":"UNSUPPORTED","message":"The operation is unsupported."}]}
 405
```

**`405`** with the error code **`UNSUPPORTED`**: `REGISTRY_STORAGE_DELETE_ENABLED=false` overrode the file's `true`.

```command
id: env-delete
question: "Run `registry:3` as **registry** on port 5000, with deletes turned **off** through an environment variable."
accept:
  - docker run -d --name registry -p 5000:5000 -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3
  - docker run -d -p 5000:5000 --name registry -e REGISTRY_STORAGE_DELETE_ENABLED=false registry:3
pattern: '^(?=.*\s-d\b)(?=.*\s--name[ =]registry\b)(?=.*\s-p 5000:5000\b)(?=.*\s-e REGISTRY_STORAGE_DELETE_ENABLED=false\b)docker run .*\sregistry:3$'
placeholder: docker run …
```

### What a wrong variable does

A misspelled name doesn't stop the registry:

```console runnable
$ docker run -d --name typo -e REGISTRY_LOG_LEVL=info -e REGISTRY_HEALTH_FILE_0_FILE=/tmp/drain registry:3 >/dev/null; sleep 2; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' typo; docker logs typo 2>&1 | grep unrecognized
running 0
time="2026-10-05T03:42:01Z" level=warning msg="Ignoring unrecognized environment variable REGISTRY_HEALTH_FILE_0_FILE"
time="2026-10-05T03:42:01Z" level=warning msg="Ignoring unrecognized environment variable REGISTRY_LOG_LEVL"
```

The registry is `running`, with a `warning` for each name it didn't recognize. `REGISTRY_LOG_LEVL` is a typo. `REGISTRY_HEALTH_FILE_0_FILE` is not: it follows the docs' rule exactly, for this part of the configuration:

```yaml
health:
  file:
    - file: /tmp/drain
```

The reason is in the parser. The comment on `Parse` (from the source, `configuration/parser.go`):

```go
// Environment variables may be used to override configuration parameters other
// than version, following the scheme below:
// v.Abc may be replaced by the value of PREFIX_ABC,
// v.Abc.Xyz may be replaced by the value of PREFIX_ABC_XYZ, and so forth
```

`Abc` and `Xyz` are the names of fields in the Go structures the file is read into. The parser upper-cases each field's name and looks up the next part of the variable's name; a part that matches no field gets the warning:

```go
		upper := strings.ToUpper(sf.Name)
		if _, present := byUpperCase[upper]; present {
			return fmt.Errorf("field name collision in configuration object: %s", sf.Name)
		}
		byUpperCase[upper] = i
	}

	fieldIndex, present := byUpperCase[path[0]]
	if !present {
		logrus.Warnf("Ignoring unrecognized environment variable %s", fullpath)
		return nil
	}
```

For almost every key, the field's name and the YAML key are the same word. Not for the health checks (from the source, `configuration/configuration.go`):

```go
type Health struct {
	// FileCheckers is a list of paths to check
	FileCheckers []FileChecker `yaml:"file,omitempty"`

	// HTTPCheckers is a list of URIs to check
	HTTPCheckers []HTTPChecker `yaml:"http,omitempty"`

	// TCPCheckers is a list of URIs to check
	TCPCheckers []TCPChecker `yaml:"tcp,omitempty"`

	// StorageDriver configures a health check on the configured storage
	// driver
	StorageDriver StorageDriver `yaml:"storagedriver,omitempty"`
}
```

The YAML key is `file`, but the field is `FileCheckers`, so the variable is `REGISTRY_HEALTH_FILECHECKERS_0_FILE`, with `0` the index in the list:

```console runnable
$ docker run -d --name drain -e REGISTRY_HEALTH_FILECHECKERS_0_FILE=/tmp/drain -e REGISTRY_HEALTH_FILECHECKERS_0_INTERVAL=1s registry:3 >/dev/null; sleep 2; docker logs drain 2>&1 | grep -c unrecognized; IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' drain); curl -s -w ' %{http_code}\n' http://$IP:5001/debug/health; docker exec drain touch /tmp/drain; sleep 2; curl -s -w ' %{http_code}\n' http://$IP:5001/debug/health; docker exec drain rm /tmp/drain; sleep 2; curl -s -w ' %{http_code}\n' http://$IP:5001/debug/health
0
{} 200
{"/tmp/drain":"file exists"} 503
{} 200
```

No warning, `0` lines. The check reports healthy, unhealthy while `/tmp/drain` exists, and healthy again once it's removed. Look for the warning after every change made through variables. The docs also recommend keeping them for single values: "Overriding configuration sections with environment variables is not recommended."

A recognized name with a bad value is a different story:

```console runnable
$ docker run -d --name badlevel -e REGISTRY_LOG_LEVEL=loud registry:3 >/dev/null; sleep 2; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' badlevel; docker logs badlevel 2>&1 | head -1
exited 1
configuration error: error parsing /etc/distribution/config.yml: parsing environment variable REGISTRY_LOG_LEVEL: invalid loglevel loud Must be one of [error, warn, info, debug]
```

The container **exited with 1**, and the first log line names the variable and the values it accepts. A file that leaves out a required section fails the same way:

```console runnable
$ cat partial.yml; docker run -d --name partial -v $PWD/partial.yml:/etc/distribution/config.yml:ro registry:3 >/dev/null; sleep 2; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' partial; docker logs partial 2>&1 | head -1
version: 0.1
http:
  addr: :5000
exited 1
configuration error: error parsing /etc/distribution/config.yml: no storage configuration provided
```

The file replaced the image's file entirely, so there is no `storage` section, and the registry refuses to start: `no storage configuration provided` (the check is in `configuration/configuration.go`). A file of your own must contain everything: copy the image's file and change it.

## The HTTP secret

The docs on `http.secret`:

> A random piece of data used to sign state that may be stored with the client to protect against tampering. For production environments you should generate a random piece of data using a cryptographically secure random generator. If you omit the secret, the registry will automatically generate a secret when it starts. **If you are building a cluster of registries behind a load balancer, you MUST ensure the secret is the same for all registries.**

The "state stored with the client" is the `_state` parameter in the access log. Run a registry with the secret `lab-secret`, push, and count those parameters:

```console runnable
$ docker run -d --name registry -p 5000:5000 -e REGISTRY_HTTP_SECRET=lab-secret registry:3 >/dev/null; sleep 2; docker tag busybox localhost:5000/lab/b:1; docker push -q localhost:5000/lab/b:1 >/dev/null 2>&1; docker logs registry 2>&1 | grep -o '_state=[^&" ]*' | wc -l
12
```

Twelve requests carried one. The state is a structure (from the source, `registry/handlers/hmac.go`):

```go
// blobUploadState captures the state serializable state of the blob upload.
type blobUploadState struct {
	// name is the primary repository under which the blob will be linked.
	Name string

	// UUID identifies the upload.
	UUID string

	// offset contains the current progress of the upload.
	Offset int64

	// StartedAt is the original start time of the upload.
	StartedAt time.Time
}
```

The registry writes it as JSON, puts a 32-byte HMAC-SHA256 of the JSON in front, keyed with the secret, and encodes the whole thing as URL-safe base64. A script on the node, `state.py`, reverses that and checks the HMAC:

```python
import sys, base64, hmac, hashlib, json
token, secret = sys.argv[1], sys.argv[2].encode()
raw = base64.urlsafe_b64decode(token)
mac, msg = raw[:32], raw[32:]
print(json.dumps(json.loads(msg), indent=2))
print('signed with', sys.argv[2] + ':', hmac.compare_digest(mac, hmac.new(secret, msg, hashlib.sha256).digest()))
```

```console runnable
$ S=$(docker logs registry 2>&1 | grep -o '_state=[^&" ]*' | head -1 | cut -d= -f2); echo ${S:0:24}…; python3 state.py $S lab-secret; python3 state.py $S other-secret | tail -1
UILQyG6hi65bGUB9sq2WEp8G…
{
  "Name": "lab/b",
  "UUID": "01a10a28-e67d-709f-a248-25691c42e6d8",
  "Offset": 0,
  "StartedAt": "2026-10-05T03:43:35.037041339Z"
}
signed with lab-secret: True
signed with other-secret: False
```

The repository `lab/b`, the upload's `UUID`, its `Offset` and `StartedAt`, signed with `lab-secret` and not with any other secret. Behind a load balancer, an upload can start on one registry and continue on another. If the second one has a different secret, the HMAC doesn't match and it refuses the upload. Several registries also need the same storage, and the docs' `redis` section for a shared cache: that is what `redis not configured` was about.

## Where the images are

The registry in `registry-data` holds `lab/b:1` and `lab/b:2`. Look inside:

```console runnable
$ docker exec registry ls /var/lib/registry/docker/registry/v2 /var/lib/registry/docker/registry/v2/repositories/lab /var/lib/registry/docker/registry/v2/repositories/lab/b
/var/lib/registry/docker/registry/v2:
blobs
repositories

/var/lib/registry/docker/registry/v2/repositories/lab:
b

/var/lib/registry/docker/registry/v2/repositories/lab/b:
_layers
_manifests
_uploads
```

Under `docker/registry/v2`, the content is kept apart from the names:

- **`blobs`** holds the content.
- **`repositories`** holds the names: `lab` is a directory, and `b` inside it is the repository. A repository has `_layers`, `_manifests` and `_uploads`, where unfinished uploads live until upload purging removes them.

The volume is a directory on the node, so `find` can list every file in the repository:

```console runnable
$ sudo sh -c 'cd /var/lib/docker/volumes/registry-data/_data/docker/registry/v2/repositories/lab/b; find . -type f | sort'
./_layers/sha256/55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07/link
./_layers/sha256/d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927/link
./_manifests/revisions/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./_manifests/tags/1/current/link
./_manifests/tags/1/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
./_manifests/tags/2/current/link
./_manifests/tags/2/index/sha256/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/link
```

Seven files, all called `link`:

- **`_manifests/tags/1/current/link`** and **`tags/2/current/link`** are the two tags.
- **`_manifests/tags/<tag>/index/sha256/<digest>/link`** records every manifest the tag has pointed to.
- **`_manifests/revisions/sha256/<digest>/link`** is a manifest this repository may serve.
- **`_layers/sha256/<digest>/link`**: the blobs this repository may serve, the layer and the config.

A tag is a small file:

```console runnable
$ sudo cat /var/lib/docker/volumes/registry-data/_data/docker/registry/v2/repositories/lab/b/_manifests/tags/1/current/link; echo
sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
```

One line, the manifest's digest. The content itself:

```console runnable
$ sudo sh -c 'cd /var/lib/docker/volumes/registry-data/_data/docker/registry/v2/blobs; find . -name data | sort; find . -name data | wc -l'
./sha256/36/365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83/data
./sha256/55/55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07/data
./sha256/d2/d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927/data
3
```

Three blobs, each in **`blobs/sha256/<first two characters>/<digest>/data`**: the manifest `365a0…`, the layer `55d2d…`, and the config `d2482…`. Two tags of one image are three blobs, not six. Push the same image to another repository:

```console runnable
$ docker tag busybox localhost:5000/lab/copy:1; docker push localhost:5000/lab/copy:1 | grep -v -i digest; sudo find /var/lib/docker/volumes/registry-data/_data/docker/registry/v2/blobs -name data | wc -l
The push refers to repository [localhost:5000/lab/copy]
55d2dadd4bbc: Mounted from lab/b

 Info -> Not all multiplatform-content is present and only the available single-platform image was pushed
         sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e -> sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
3
```

**`Mounted from lab/b`**: the daemon asked the registry to mount the blob from `lab/b` instead of uploading it again (a cross-repository mount, from [[images-and-registries]]). The count is still **3**: `lab/copy` got link files, and no new blob.

```diagram registry-storage-layout
A tag is a file that holds a digest; each repository has link files for the manifests and layers it may use; the content itself is stored once, in blobs, by digest.
```

The link files also decide what a repository may serve. Push `alpine:3.22` as `lab/a`, then ask both `lab/a` and `lab/b` for its layer:

```console runnable
$ docker tag alpine:3.22 localhost:5000/lab/a:1; docker push -q localhost:5000/lab/a:1 >/dev/null 2>&1; L=$(curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/lab/a/manifests/1 | jq -r '.layers[0].digest'); echo $L; curl -s -o /dev/null -w 'lab/a %{http_code}\n' -I localhost:5000/v2/lab/a/blobs/$L; curl -s -o /dev/null -w 'lab/b %{http_code}\n' -I localhost:5000/v2/lab/b/blobs/$L; curl -s localhost:5000/v2/lab/b/blobs/$L; echo
sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
lab/a 200
lab/b 404
{"errors":[{"code":"BLOB_UNKNOWN","message":"blob unknown to registry","detail":"sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"}]}
```

The blob is in `blobs`, and `lab/a` serves it with `200`. `lab/b` has no link to it, so it answers **`404`** with **`BLOB_UNKNOWN`**. Repositories share storage without seeing each other's content.

```quiz
id: shared-blobs
question: "`team/api:1` and `team/worker:1` are both built on the same 30 MB base layer. How much space does that layer take in the registry?"
options:
  - text: "30 MB: it is one blob, and each repository has a link to it"
    correct: true
  - text: "60 MB: each repository keeps its own copy"
    why: "Repositories hold link files; the content is under blobs, once per digest."
  - text: "Nothing, until someone pulls it"
    why: "A push uploads the blob; it is stored then."
explain: "Content is addressed by digest and stored once."
```

### Storage drivers

`filesystem` is one of the **storage drivers**, the parts that read and write the registry's content. The docs list five: `inmemory` ("exists solely for reference and testing"), `filesystem`, `s3`, `azure` and `gcs`. `oss` and `swift` are "NO LONGER SUPPORTED", and "New storage drivers are not currently being accepted". With an object store, several registry containers can share one bucket:

```yaml
storage:
  s3:
    region: eu-west-1
    bucket: team-registry
```

## Backing up and restoring

With the `filesystem` driver, everything is plain files, so a copy of the directory is a complete backup. Stop the registry first so no upload is half-written, archive the volume with a throwaway container, and start it again:

```console runnable
$ docker stop registry >/dev/null; docker run --rm -v registry-data:/data:ro -v $PWD:/backup busybox tar -C /data -czf /backup/registry.tgz .; docker start registry >/dev/null; ls -l registry.tgz | awk '{print $5, $9}'
6030586 registry.tgz
```

- **`-v registry-data:/data:ro`** mounts the volume read-only in a `busybox` container.
- **`-v $PWD:/backup`** mounts the current directory, where the archive goes.
- **`tar -C /data -czf /backup/registry.tgz .`** archives the volume's contents, compressed: about 6 MB, mostly alpine and busybox layers.

To restore, unpack the archive into a new volume, and start a registry on it:

```console runnable
$ docker volume create restored >/dev/null; docker run --rm -v restored:/data -v $PWD:/backup busybox tar -C /data -xzf /backup/registry.tgz; docker run -d --name restored -p 5003:5000 -v restored:/var/lib/registry registry:3 >/dev/null; sleep 2; curl -s localhost:5003/v2/_catalog; curl -s localhost:5003/v2/lab/b/tags/list
{"repositories":["lab/a","lab/b","lab/copy"]}
{"name":"lab/b","tags":["1","2"]}
```

All three repositories and both tags of `lab/b` are back. *The registry HTTP API* explains `_catalog` and `tags/list`. When the registry can't stop, the docs' `maintenance.readonly` setting refuses writes while you copy: "This mode is useful to temporarily prevent writes to the backend storage". *Deleting images and reclaiming space* uses it.

## Health and metrics

The debug server listens on 5001 and is not published. Reach it from inside the container, with the `wget` the image includes:

```console runnable
$ docker exec registry wget -qO- localhost:5001/debug/health; echo; docker exec registry wget -qO- localhost:5001/metrics | grep -c '^registry_'
{}
443
```

- **`/debug/health`** answers **`{}`**: no check is failing.
- **`/metrics`** returns Prometheus text, and **443** of its lines are `registry_` samples.

The request counter, by status code, handler and method:

```console runnable
$ docker exec registry wget -qO- localhost:5001/metrics | grep '^registry_http_requests_total'
registry_http_requests_total{code="200",handler="blob",method="head"} 3
registry_http_requests_total{code="200",handler="manifest",method="get"} 1
registry_http_requests_total{code="200",handler="manifest",method="head"} 1
registry_http_requests_total{code="201",handler="blob_upload",method="post"} 2
registry_http_requests_total{code="201",handler="blob_upload_chunk",method="put"} 4
registry_http_requests_total{code="201",handler="manifest",method="put"} 4
registry_http_requests_total{code="202",handler="blob_upload",method="post"} 4
registry_http_requests_total{code="404",handler="blob",method="get"} 1
registry_http_requests_total{code="404",handler="blob",method="head"} 7
registry_http_requests_total{code="404",handler="manifest",method="head"} 4
registry_http_requests_total{code="405",handler="manifest",method="delete"} 1
```

Every number can be accounted for from this registry's life so far:

- **`manifest put 201` = 4**: `lab/b:1`, `lab/b:2`, `lab/copy:1` and `lab/a:1`.
- **`manifest head 404` = 4**: before each of those four pushes, the daemon checked whether the tag existed.
- **`blob_upload post 202` = 4** and **`blob_upload_chunk put 201` = 4**: four new blobs started and finished, a layer and a config each for `lab/b` and `lab/a`.
- **`blob_upload post 201` = 2**: the two blobs mounted into `lab/copy`.
- **`blob head 404` = 7** and **`blob head 200` = 3**: the daemon checking each blob before pushing (missing for `lab/b:1`, `lab/copy` and `lab/a`, present for `lab/b:2`), plus the two `HEAD` requests for alpine's layer.
- **`blob get 404` = 1**: the `BLOB_UNKNOWN` request.
- **`manifest delete 405` = 1**: the refused delete.
- **`manifest head 200` = 1** and **`manifest get 200` = 1**: the delete's `HEAD`, and the `GET` that found alpine's layer.

The other metrics it describes:

```console runnable
$ docker exec registry wget -qO- localhost:5001/metrics | grep '^# HELP registry_' | cut -d' ' -f3 | sort | tr '\n' ' '; echo
registry_http_in_flight_requests registry_http_request_duration_seconds registry_http_request_size_bytes registry_http_requests_total registry_http_response_size_bytes registry_proxy_hits_total registry_proxy_misses_total registry_proxy_pulled_bytes_total registry_proxy_pushed_bytes_total registry_proxy_requests_total registry_storage_action_seconds registry_storage_cache_errors_total registry_storage_cache_hits_total registry_storage_cache_requests_total
```

- **`registry_http_*`**: requests in flight, their duration, and the sizes of requests and responses.
- **`registry_proxy_*`**: hits, misses and bytes for a pull-through cache. *Pull-through caches* in this module makes one.
- **`registry_storage_*`**: how long storage actions take, and the blob descriptor cache's requests, hits and errors.

The docs on the debug server: "Sensitive information may be available via the debug endpoint. Please be certain that access to the debug endpoint is locked down in a production environment. The debug endpoint should not be exposed publicly to the internet." If you publish it, use `-p 127.0.0.1:5001:5001`, which keeps it on the host. *Engine and container metrics* in [[debugging]] shows how Prometheus scrapes an endpoint like this.

### Taking a registry out of rotation

The `health.file` check fails while a file exists: "You can use this mechanism to bring a registry out of rotation by creating a file" (from the docs). A configuration that turns it on:

```console runnable
$ cat health.yml
version: 0.1
storage:
  filesystem:
    rootdirectory: /var/lib/registry
http:
  addr: :5000
  debug:
    addr: :5001
health:
  file:
    - file: /tmp/drain
      interval: 1s
```

```console runnable
$ docker run -d --name drain -v $PWD/health.yml:/etc/distribution/config.yml:ro registry:3 >/dev/null; sleep 2; IP=$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' drain); curl -s -w ' %{http_code}\n' http://$IP:5001/debug/health; docker exec drain touch /tmp/drain; sleep 2; curl -s -w ' %{http_code}\n' http://$IP:5001/debug/health; curl -s -o /dev/null -w '/v2/ %{http_code}\n' http://$IP:5000/v2/
{} 200
{"/tmp/drain":"file exists"} 503
/v2/ 503
```

While `/tmp/drain` exists, `/debug/health` answers **`503`** with the failing check, and so does the registry API itself: **`/v2/` answers `503`**. A failing health check takes the whole registry out of service, not just the health endpoint. A load balancer stops sending requests to it, and removing the file brings it back, as the run with `FILECHECKERS` showed.

```quiz
id: env-field-name
question: "You want the health check `health.file[0].file: /tmp/drain` through an environment variable. Which name works with registry:3?"
options:
  - text: "`REGISTRY_HEALTH_FILECHECKERS_0_FILE`"
    correct: true
  - text: "`REGISTRY_HEALTH_FILE_0_FILE`"
    why: "The parser matches Go field names, and the field for `file` is `FileCheckers`. This name is ignored with a warning."
  - text: "`REGISTRY_HEALTH_FILE_FILE`"
    why: "`file` is a list, so the variable needs an index, and the field name is still `FileCheckers`."
explain: "Variables follow the names of the Go fields, which are almost always the YAML keys. Check the log for `Ignoring unrecognized environment variable`."
```

```quiz
id: shared-secret
question: "Two registries share one S3 bucket behind a load balancer. Neither sets `http.secret`. Which operation fails?"
options:
  - text: "A push whose upload starts on one registry and continues on the other"
    correct: true
  - text: "Every pull"
    why: "Pulls carry no signed state; the secret signs upload state."
  - text: "Nothing: each registry generates a secret, and they are identical"
    why: "Each generates its own random secret, so the HMAC of one doesn't verify on the other."
explain: "The `_state` parameter of an upload is signed with the secret, and the registry that receives the next request checks it."
```

```quiz
id: drain-file
question: "A registry has a `health.file` check on `/tmp/drain`, and someone creates that file. What does `GET /v2/` answer?"
options:
  - text: "`503`, until the file is removed"
    correct: true
  - text: "`200`: only `/debug/health` changes"
    why: "A failing health check makes the API answer 503 too."
  - text: "The container stops"
    why: "It keeps running; it only answers 503."
explain: "That is how a file takes a registry out of rotation."
```

## Practice

```task
id: registry-volume
title: Give the registry a named volume
goal: |
  The registry **registry** on port 5000 keeps `team/api:1` and `team/api:2` in an anonymous volume. Replace it with a registry of the same name and port that keeps its data in the named volume **registry-data** and restarts unless stopped. Both tags must survive.
hints:
  - "`docker run --rm --volumes-from registry -v registry-data:/new alpine cp -a /var/lib/registry/. /new/` copies the data while the old container is stopped."
  - "Then remove the old container, and run the new one with `-v registry-data:/var/lib/registry --restart unless-stopped`."
setup: |
  mkdir -p /home/learner/lab/reg
  docker rm -f registry >/dev/null 2>&1
  docker volume rm registry-data >/dev/null 2>&1
  docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  sleep 1
  for t in 1 2; do docker tag alpine:3.22 localhost:5000/team/api:$t; docker push -q localhost:5000/team/api:$t >/dev/null; docker rmi localhost:5000/team/api:$t >/dev/null; done
checks:
  - name: registry keeps its data in registry-data
    run: docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' registry
    expect: volume registry-data /var/lib/registry
  - name: It restarts unless stopped
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Running}}' registry
    expect: unless-stopped true
  - name: team/api still has both tags
    run: curl -s --max-time 3 localhost:5000/v2/team/api/tags/list
    expect: '{"name":"team/api","tags":["1","2"]}'
    within: 6
solution: |
  docker volume create registry-data
  docker stop registry
  docker run --rm --volumes-from registry -v registry-data:/new alpine:3.22 cp -a /var/lib/registry/. /new/
  docker rm -v registry
  docker run -d --name registry --restart unless-stopped -p 5000:5000 -v registry-data:/var/lib/registry registry:3
```

```task
id: drain-switch
title: A registry you can drain
goal: |
  Run `registry:3` as **drainable**, with the API on port **5004** and the debug server on **127.0.0.1:5005**. Using environment variables only, add a health check that fails while **/tmp/drain** exists in the container, checked every **1s**. Make sure the log has no `Ignoring unrecognized environment variable` line.
hints:
  - "The debug server listens on 5001 in the container: `-p 127.0.0.1:5005:5001`."
  - "The YAML key is `health.file`, but the Go field is `FileCheckers`: `REGISTRY_HEALTH_FILECHECKERS_0_FILE` and `REGISTRY_HEALTH_FILECHECKERS_0_INTERVAL`."
setup: |
  docker rm -f -v drainable >/dev/null 2>&1
  true
checks:
  - name: The variables are recognized
    run: docker inspect drainable >/dev/null && docker logs drainable 2>&1 | grep -c 'Ignoring unrecognized'
    expect: "0"
  - name: Two REGISTRY_HEALTH_FILECHECKERS_0_ variables are set
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' drainable | grep -c '^REGISTRY_HEALTH_FILECHECKERS_0_'
    expect: "2"
  - name: The debug server answers on 127.0.0.1:5005
    run: curl -s --max-time 3 127.0.0.1:5005/debug/health
    expect: "{}"
    within: 6
  - name: Creating /tmp/drain makes the API answer 503
    run: docker exec drainable touch /tmp/drain && sleep 3 && curl -s -o /dev/null --max-time 3 -w '%{http_code}' localhost:5004/v2/; docker exec drainable rm -f /tmp/drain
    expect: "503"
solution: |
  docker run -d --name drainable -p 5004:5000 -p 127.0.0.1:5005:5001 -e REGISTRY_HEALTH_FILECHECKERS_0_FILE=/tmp/drain -e REGISTRY_HEALTH_FILECHECKERS_0_INTERVAL=1s registry:3
```

```exercise
id: registry-config
title: A configuration of your own
prompt: |
  Write `~/lab/reg/config.yml` for `registry:3`. It must listen on port 5000, log at level **info**, store images under **/data**, allow deletes, use the HTTP secret **lab-secret-19**, and add the response header **X-Served-By: lab-registry** to every response. The checks start it as **cfg-registry** on port 5002 and push to it.
file: /home/learner/lab/reg/config.yml
lang: yaml
starter: |
  version: 0.1
  log:
    level: debug
  http:
    addr: :5000
lint:
  - name: Sets the header under http.headers
    match: 'headers:\s*\n\s+X-Served-By:'
before: |
  docker rm -f cfg-registry >/dev/null 2>&1
  # a bind mount whose source does not exist makes Docker create a DIRECTORY at that path, and
  # the learner's own `cat > config.yml` would then fail with "Is a directory". Stop first.
  [ -f /home/learner/lab/reg/config.yml ] || { echo "there is no /home/learner/lab/reg/config.yml to serve yet"; exit 0; }
  docker run -d --name cfg-registry -p 5002:5000 -v /home/learner/lab/reg/config.yml:/etc/distribution/config.yml:ro registry:3 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5002/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5002/check/alpine:1
  docker push -q localhost:5002/check/alpine:1 >/dev/null 2>&1
checks:
  - name: Every response has X-Served-By
    run: curl -sI --max-time 3 localhost:5002/v2/ | tr -d '\r' | grep -i '^x-served-by'
    expect: 'X-Served-By: lab-registry'
  - name: Images are stored under /data
    run: docker exec cfg-registry ls /data/docker/registry/v2/repositories
    expect: check
  - name: Deletes are allowed
    run: |-
      d=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5002/v2/check/alpine/manifests/1 | tr -d '\r' | awk 'tolower($1) == "docker-content-digest:" {print $2}')
      curl -s -o /dev/null -w '%{http_code}' -X DELETE localhost:5002/v2/check/alpine/manifests/$d
    expect: "202"
  - name: It logs at info, with the HTTP secret set
    run: docker logs cfg-registry 2>&1 | grep -e 'level=debug' -e 'No HTTP secret' | wc -l
    expect: "0"
  - name: The secret is lab-secret-19
    run: grep -Eq '^[[:space:]]+secret:[[:space:]]*"?lab-secret-19"?[[:space:]]*$' /home/learner/lab/reg/config.yml && echo set
    expect: set
setup: mkdir -p /home/learner/lab/reg
solution: |
  version: 0.1
  log:
    level: info
  storage:
    filesystem:
      rootdirectory: /data
    delete:
      enabled: true
  http:
    addr: :5000
    secret: lab-secret-19
    headers:
      X-Served-By: [lab-registry]
```

```mistakes Common mistakes
- **No volume.** The images live in an anonymous volume that one `docker rm -v` deletes, as the docs' own "Stop a local registry" command does.
- **A config file with only the keys you changed.** It replaces the image's file, and without `storage` the registry exits with `no storage configuration provided`. Use environment variables to change single keys.
- **Trusting a variable without reading the log.** A name that matches no field is ignored with a warning, and the registry runs without your setting. `health.file` is `FILECHECKERS`.
- **Several registries without a shared `http.secret`.** Uploads that move between them fail the HMAC check.
- **Copying the storage directory while pushes run.** Stop the registry, or make it read-only, first.
- **Publishing the debug port.** It can expose sensitive information; keep it on `127.0.0.1` or a monitoring network.
```
