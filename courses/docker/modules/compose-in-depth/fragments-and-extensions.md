---
id: fragments-and-extensions
title: YAML anchors and extension fields
summary: "Ten services with the same logging, restart policy and environment make a long file where one copy is always out of date. Define the shared parts once with YAML anchors, merge them into services with `<<`, keep them in `x-` extension fields that Compose ignores, and learn the one limit that catches everyone: the merge is shallow."
minutes: 26
objectives:
  - Define a fragment once with an anchor and reuse it with an alias
  - Merge a fragment into a mapping with `<<` and override single keys
  - Keep fragments and your own metadata in `x-` extension fields
  - Predict what a shallow merge keeps and loses
  - "Merge several fragments into one mapping, and say which of them wins a contested key"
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

Both services get the same logging mapping, and changing it in one place changes both:

```console runnable
$ docker compose config --format json | jq -c '.services | map_values(.logging)'
{"api":{"driver":"json-file","options":{"max-file":"3","max-size":"10m"}},"web":{"driver":"json-file","options":{"max-file":"3","max-size":"10m"}}}
```

Two identical mappings, and no `x-logging` anywhere in the result — the anchor was a place to keep the value, and the expansion happened before Compose saw the file.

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

```console runnable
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

```console runnable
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
  nested:
    logging:
      <<: *logging
      options:
        <<: *log-options
        max-size: 1m
```

```console runnable
$ docker compose config --format json | jq -c .services.nested.logging
{"driver":"json-file","options":{"max-file":"3","max-size":"1m"}}
```

`max-file` survives and `max-size` is the local one. Two anchors for one setting looks like a lot of ceremony for a single key, and it is the only thing that works: each level of nesting you want to override needs its own anchor at that level.

## Several fragments at once

`<<` also takes a **list** of aliases, which the parser's own error message gives away — "map merge requires map **or sequence of maps**". Two fragments that disagree:

```yaml
x-base: &base
  restart: unless-stopped
  init: true
x-obs: &obs
  restart: always
  logging:
    driver: json-file

services:
  both:
    <<: [*base, *obs]
  reversed:
    <<: [*obs, *base]
  localwins:
    <<: [*base, *obs]
    restart: "no"
```

```console runnable
$ docker compose config --format json | jq -c '.services | map_values({restart, init, logging})'
{"both":{"restart":"unless-stopped","init":true,"logging":{"driver":"json-file"}},"localwins":{"restart":"no","init":true,"logging":{"driver":"json-file"}},"reversed":{"restart":"always","init":true,"logging":{"driver":"json-file"}}}
```

Read `restart` across the three. `both` gets `unless-stopped`, from `*base`; `reversed` gets `always`, from `*obs`. **The earlier fragment in the list wins**, which is the opposite of what a reader who has met Bake's `inherits` will expect — there a later parent overrides an earlier one. The YAML merge-key spec puts it as "keys in the earlier mapping take precedence", and the mental model that makes it stick is that `<<` fills in keys that are not set yet rather than overwriting keys that are. The uncontested keys, `init` and `logging`, come through from whichever fragment has them either way.

`localwins` settles the remaining question: a key written next to `<<` beats every fragment in the list, exactly as it beats a single one.

Two more limits:

- **`<<` merges mappings only.** Lists cannot be merged; an alias can only repeat a whole list.
- **Anchors live in one file.** An alias cannot refer to an anchor in another file, even one stacked with `-f` or included. Across files, use the merge rules and `extends` from the last lesson.

Both break with a **YAML parser** error rather than a Compose one, which is why they are worth
seeing once. Neither message mentions Compose, a service, or the rule it broke:

```console runnable
$ docker compose config
failed to parse /home/learner/lab/cid/frag/compose.yaml: yaml: construct errors: line 1: go-yaml load error in constructor at L3.C5: map merge requires map or sequence of maps as the value
```

That is `<<: *ports` where `ports` anchors a list. "map merge requires map or sequence of maps" is
the whole rule, phrased from the parser's side — and as the section above showed, the "sequence of
maps" half is a feature rather than a consolation. A scalar fails the same way:

```console runnable
$ docker compose config
failed to parse /home/learner/lab/cid/frag/compose.yaml: yaml: construct errors: line 1: go-yaml load error in constructor at L1.C12: map merge requires map or sequence of maps as the value
```

That one is `<<: *restart` where `restart` anchors the string `unless-stopped`. The same anchor
used the way it was meant to be is fine, which is the useful contrast — the anchor was never the
problem, `<<` was:

```console runnable
$ docker compose config --format json | jq -c '.services | map_values(.restart)'
{"api":"unless-stopped","web":"unless-stopped"}
```

The cross-file case reads even less like its cause:

```console runnable
$ docker compose config
go-yaml load error in composer at L6.C11: unknown anchor 'log' referenced
$ docker compose config
go-yaml load error in composer at L8.C11: unknown anchor 'log' referenced
```

The first is stacked with `-f`, the second goes through `include`, and both name the alias rather
than the file, so it reads like a misspelling. A control settles that it is about files and not
about the anchor: move the same anchor and alias into one file and it resolves normally.

```console runnable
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

Run that one if the answer was not obvious:

```console runnable
$ docker compose config --format json | jq -c .services.web.healthcheck
{"test":["CMD","true"],"timeout":"3s","interval":"10s","retries":2}
```

Four keys: two from the fragment untouched, one replaced, one added.

## Extension fields for your own data

`x-` fields are allowed inside services, networks and volumes as well as at the top level. Compose carries them in the model and ignores them, so tools that read Compose files can keep their settings there:

```yaml
services:
  web:
    image: nginx:alpine
    x-owner: team-web
    x-alert-channel: "#web-oncall"
```

They are also allowed inside a nested block such as `deploy`, which the reference does not spell
out. One file with an `x-` field at five different depths, read both ways:

```console runnable
$ docker compose config | grep 'x-'
      x-why: sized for the nightly job
    x-owner: team-web
    x-note: kept here too
    x-backup: nightly
x-top: a top-level note
$ docker compose config --format json | jq -c '{top: .["x-top"], svc: .services.web["x-owner"], deploy: .services.web.deploy["x-why"], vol: .volumes.data["x-backup"], net: .networks.default["x-note"]}'
{"top":"a top-level note","svc":null,"deploy":null,"vol":null,"net":null}
```

The YAML form keeps all five. The JSON form keeps **only the top-level one** and drops the other
four — service, `deploy`, volume and network alike. That is worth knowing before you write a tool
around `--format json`: the form that is easier to parse is the one that throws your metadata away.
Read `x-` fields from the YAML output, or keep them at the top level where both forms carry them.

The `x-` prefix is what buys that tolerance, and it is the prefix rather than the shape of the
value. Drop it and the identical key is rejected by validation:

```console runnable
$ docker compose config
validating /home/learner/lab/cid/frag/compose.yaml: services.web additional properties 'my-tool' not allowed
$ docker compose config   # the same key at the top level
validating /home/learner/lab/cid/frag/compose.yaml:  additional properties 'my-top' not allowed
```

Both are validation errors rather than parser ones, so they name the path: `services.web` for the
first, and for the second an empty path, which is why that line has two spaces in it. An empty path
means the document root.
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
  `~/lab/cid/dry/compose.yaml` repeats the same `logging`, `restart` and `environment` in three services. Rewrite it so the shared values are defined once, in `x-` extension fields with anchors, and merged into each service. The model Compose runs must not change: the checker compares `docker compose config` before and after. Start the project.
hints:
  - "Put the shared logging mapping under `x-logging: &logging` and use `logging: *logging`."
  - "For environment, merge the shared part with `<<: *env` and keep each service's own `ROLE`."
  - "`restart: unless-stopped` is a scalar; an anchor on it works too, but a fragment holding it and the logging is neater."
setup: |
  docker compose -p dry down >/dev/null 2>&1
  rm -rf /home/learner/lab/cid/dry && mkdir -p /home/learner/lab/cid/dry && cd /home/learner/lab/cid/dry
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
  docker compose config --format json | jq -S .services > /home/learner/lab/cid/.dry-before.json
checks:
  - name: The file uses x- fields, anchors and merges
    run: |-
      cd /home/learner/lab/cid/dry && grep -Eq '^x-[a-z-]+: *&' compose.yaml && grep -q '<<: \*' compose.yaml && [ "$(grep -c 'max-size' compose.yaml)" -eq 1 ] && echo dry
    expect: dry
  - name: The model is the same as before
    run: cd /home/learner/lab/cid/dry && docker compose config --format json | jq -S .services | cmp -s - /home/learner/lab/cid/.dry-before.json && echo same
    expect: same
  - name: All three services run with the shared logging
    run: for s in web api worker; do docker inspect dry-$s-1 -f '{{.HostConfig.LogConfig.Config}} {{.HostConfig.RestartPolicy.Name}}'; done | sort -u
    expect: map[max-file:3 max-size:10m] unless-stopped
solution: |
  cd /home/learner/lab/cid/dry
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
  cd ~
```

```mistakes Common mistakes
- **Overriding one nested key and losing its siblings.** `<<` is shallow: a local `options:` replaces the fragment's whole `options`.
- **Trying to merge lists with `<<`.** It merges a mapping, or a list *of* mappings; repeat whole lists with a plain alias.
- **Expecting the last fragment in `<<: [*a, *b]` to win.** The first one does. Bake's `inherits` works the other way round.
- **Reading `x-` fields from `--format json`.** It keeps only the top-level ones; the YAML output keeps them all.
- **Aliasing an anchor from another file.** Anchors do not cross files, not even with `include` or `-f`.
- **Top-level keys without `x-`.** Compose rejects unknown top-level keys; extension fields must start with `x-`.
```
