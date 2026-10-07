---
id: fragments-and-extensions
title: YAML anchors and extension fields
summary: "Ten services with the same logging, restart policy and environment make a long file where one copy is always out of date. Define the shared parts once with YAML anchors, merge them into services with `<<`, keep them in `x-` extension fields that Compose ignores, and learn the one limit that catches everyone: the merge is shallow."
minutes: 18
objectives:
  - Define a fragment once with an anchor and reuse it with an alias
  - Merge a fragment into a mapping with `<<` and override single keys
  - Keep fragments and your own metadata in `x-` extension fields
  - Predict what a shallow merge keeps and loses
sources:
  - title: "Compose file reference: fragments"
    url: https://docs.docker.com/reference/compose-file/fragments/
  - title: "Compose file reference: extensions"
    url: https://docs.docker.com/reference/compose-file/extension/
resources:
  - title: "YAML 1.2: anchors and aliases"
    url: https://yaml.org/spec/1.2.2/#692-node-anchors
    kind: reference
    note: "The YAML feature itself: & names a node, * refers to it."
  - title: "Merge key language-independent type"
    url: https://yaml.org/type/merge.html
    kind: reference
    note: "The << merge key, which Compose supports although YAML 1.2 dropped it from the core schema."
---

## Anchors and aliases

YAML can name any value and refer to it later. `&name` sets an **anchor** on a value, and `*name` is an **alias** that repeats it. The parser expands aliases before Compose sees the file, so to Compose it is as if you had typed the value twice.

Where to put the value you want to reuse? Compose rejects unknown top-level keys, except those starting with **`x-`**: extension fields, which Compose ignores and leaves to you. They are the place for fragments:

```yaml
x-logging: &logging
  driver: json-file
  options:
    max-size: 10m
    max-file: "3"

services:
  web:
    image: nginx:alpine
    logging: *logging
  api:
    image: alpine
    command: sleep 1d
    logging: *logging
```

Both services get the same logging mapping, and changing it in one place changes both.

## Merging with <<

An alias repeats a value as it is. To take a fragment and add or change keys, merge it into a mapping with the **merge key** `<<`. Keys written next to it win:

```yaml
x-env: &env
  TZ: UTC
  LOG_FORMAT: json

services:
  web:
    environment:
      <<: *env
      ROLE: web                 # added
  api:
    environment:
      <<: *env
      TZ: Europe/Berlin         # replaces the fragment's TZ
```

`docker compose config` shows the expanded result, so you can check what each service really got:

```console
$ docker compose config --format json | jq -c '.services | map_values(.environment)'
{"api":{"LOG_FORMAT":"json","TZ":"Europe/Berlin"},"web":{"LOG_FORMAT":"json","ROLE":"web","TZ":"UTC"}}
```

```diagram compose-anchor-merge
`<<` copies the fragment's top-level keys; a key you write replaces the fragment's whole value for that key.
```

## The merge is shallow

`<<` works one level deep. A key you write replaces the fragment's value for that key entirely, even when both are mappings:

```yaml
services:
  api:
    logging:
      <<: *logging
      options:
        max-size: 1m
```

```console
$ docker compose config --format json | jq -c .services.api.logging
{"driver":"json-file","options":{"max-size":"1m"}}
```

`max-file` is gone: the local `options` replaced the fragment's `options`. To change one nested key, anchor the nested mapping too and merge it at that level:

```yaml
x-log-options: &log-options
  max-size: 10m
  max-file: "3"
x-logging: &logging
  driver: json-file
  options: *log-options

services:
  api:
    logging:
      <<: *logging
      options:
        <<: *log-options
        max-size: 1m
```

Two more limits:

- **`<<` merges mappings only.** Lists cannot be merged; an alias can only repeat a whole list.
- **Anchors live in one file.** An alias cannot refer to an anchor in another file, even one stacked with `-f` or included. Across files, use the merge rules and `extends` from the last lesson.

Both break with a **YAML parser** error rather than a Compose one, which is why they are worth
seeing once. Neither message mentions Compose, a service, or the rule it broke:

```console
$ docker compose config
failed to parse /root/lab/cid/frag/compose.yaml: yaml: construct errors: line 1: go-yaml load error in constructor at L3.C5: map merge requires map or sequence of maps as the value
```

That is `<<: *ports` where `ports` anchors a list. "map merge requires map or sequence of maps" is
the whole rule, phrased from the parser's side. The cross-file case reads even less like its cause:

```console
$ docker compose config
go-yaml load error in composer at L6.C11: unknown anchor 'log' referenced
$ docker compose config
go-yaml load error in composer at L8.C11: unknown anchor 'log' referenced
```

The first is stacked with `-f`, the second goes through `include`, and both name the alias rather
than the file, so it reads like a misspelling. A control settles that it is about files and not
about the anchor: move the same anchor and alias into one file and it resolves normally.

```console
$ docker compose config --format json | jq -c '.services.web.logging'
{"driver":"json-file","options":{"max-size":"10m"}}
```

```quiz
id: shallow-merge
question: "`x-hc: &hc {interval: 10s, timeout: 3s, retries: 5}`. A service has `healthcheck: {<<: *hc, test: [\"CMD\", \"true\"], retries: 2}`. What healthcheck does it get?"
options:
  - text: "interval 10s, timeout 3s, retries 2, and the test"
    correct: true
  - text: "Only test and retries"
    why: "<< copies every key of the fragment first; the local keys are then added or replaced."
  - text: "retries 5, because the fragment wins"
    why: Local keys win over merged ones.
explain: "Here every value is a scalar, so the shallow merge does exactly what you expect. It only surprises you when a local key holds a nested mapping."
```

## Extension fields for your own data

`x-` fields are allowed inside services, networks and volumes as well as at the top level. Compose carries them in the model and ignores them, so tools that read Compose files can keep their settings there:

```yaml
services:
  web:
    image: nginx:alpine
    x-owner: team-web
    x-alert-channel: "#web-oncall"
```

```sh
docker compose config | grep 'x-'
```

The JSON form of `config` leaves service-level extension fields out, so read them from the YAML output. Both halves of that are worth seeing, because the
same file answers differently depending on which form you ask for:

```console
$ docker compose config | grep 'x-'
    x-alert-channel: '#web-oncall'
    x-owner: team-web
    x-note: kept here too
$ docker compose config --format json | jq -c '{svc: .services.web["x-owner"], net: .networks.default["x-note"]}'
{"svc":null,"net":null}
```

The `x-` prefix is what buys that tolerance, and it is the prefix rather than the shape of the
value. Drop it and the identical key is rejected by validation:

```console
$ docker compose config
validating /root/lab/cid/frag/compose.yaml: services.web additional properties 'my-tool' not allowed
```
 Compose Bridge, at the end of this module, is one tool that reads a Compose file's model; its templates can use such fields.

```command
id: config-json
question: "Print the fully expanded model, with anchors resolved and variables substituted, as JSON."
accept:
  - docker compose config --format json
  - docker compose config --format=json
pattern: '^docker compose config --format[ =]json$'
placeholder: docker compose …
```

## Practice

```task
id: dry-stack
title: One definition of the defaults
goal: |
  `/root/lab/cid/dry/compose.yaml` repeats the same `logging`, `restart` and `environment` in three services. Rewrite it so the shared values are defined once, in `x-` extension fields with anchors, and merged into each service. The model Compose runs must not change: the checker compares `docker compose config` before and after. Start the project.
hints:
  - "Put the shared logging mapping under `x-logging: &logging` and use `logging: *logging`."
  - "For environment, merge the shared part with `<<: *env` and keep each service's own `ROLE`."
  - "`restart: unless-stopped` is a scalar; an anchor on it works too, but a fragment holding it and the logging is neater."
setup: |
  docker compose -p dry down >/dev/null 2>&1
  rm -rf /root/lab/cid/dry && mkdir -p /root/lab/cid/dry && cd /root/lab/cid/dry
  cat > compose.yaml <<'EOF'
  name: dry
  services:
    web:
      image: nginx:alpine
      restart: unless-stopped
      logging:
        driver: json-file
        options:
          max-size: 10m
          max-file: "3"
      environment:
        TZ: UTC
        LOG_FORMAT: json
        ROLE: web
    api:
      image: alpine
      command: sleep 1d
      restart: unless-stopped
      logging:
        driver: json-file
        options:
          max-size: 10m
          max-file: "3"
      environment:
        TZ: UTC
        LOG_FORMAT: json
        ROLE: api
    worker:
      image: alpine
      command: sleep 1d
      restart: unless-stopped
      logging:
        driver: json-file
        options:
          max-size: 10m
          max-file: "3"
      environment:
        TZ: UTC
        LOG_FORMAT: json
        ROLE: worker
  EOF
  docker compose config --format json | jq -S .services > /root/lab/cid/.dry-before.json
checks:
  - name: The file uses x- fields, anchors and merges
    run: |-
      cd /root/lab/cid/dry && grep -Eq '^x-[a-z-]+: *&' compose.yaml && grep -q '<<: \*' compose.yaml && [ "$(grep -c 'max-size' compose.yaml)" -eq 1 ] && echo dry
    expect: dry
  - name: The model is the same as before
    run: cd /root/lab/cid/dry && docker compose config --format json | jq -S .services | cmp -s - /root/lab/cid/.dry-before.json && echo same
    expect: same
  - name: All three services run with the shared logging
    run: for s in web api worker; do docker inspect dry-$s-1 -f '{{.HostConfig.LogConfig.Config}} {{.HostConfig.RestartPolicy.Name}}'; done | sort -u
    expect: map[max-file:3 max-size:10m] unless-stopped
solution: |
  cd /root/lab/cid/dry
  cat > compose.yaml <<'EOF'
  name: dry
  x-defaults: &defaults
    restart: unless-stopped
    logging:
      driver: json-file
      options:
        max-size: 10m
        max-file: "3"
  x-env: &env
    TZ: UTC
    LOG_FORMAT: json
  services:
    web:
      <<: *defaults
      image: nginx:alpine
      environment:
        <<: *env
        ROLE: web
    api:
      <<: *defaults
      image: alpine
      command: sleep 1d
      environment:
        <<: *env
        ROLE: api
    worker:
      <<: *defaults
      image: alpine
      command: sleep 1d
      environment:
        <<: *env
        ROLE: worker
  EOF
  docker compose up -d
  cd /root
```

```mistakes Common mistakes
- **Overriding one nested key and losing its siblings.** `<<` is shallow: a local `options:` replaces the fragment's whole `options`.
- **Trying to merge lists with `<<`.** It only merges mappings; repeat whole lists with an alias.
- **Aliasing an anchor from another file.** Anchors do not cross files, not even with `include` or `-f`.
- **Top-level keys without `x-`.** Compose rejects unknown top-level keys; extension fields must start with `x-`.
```
