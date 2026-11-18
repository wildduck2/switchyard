---
id: json-config-and-admin-api
title: "The JSON config and the admin API"
summary: "Under every Caddyfile is a JSON document, and that document is what Caddy runs. Write one by hand and start Caddy with it, read it back through the admin API, change one value with PATCH, add an upstream with POST and remove it with DELETE, watch a change Caddy cannot carry out roll back, guard two writers with ETag and If-Match, and replace the whole thing with POST /load. Then the catch: a restart reads the file, not the changes, unless Caddy resumes from its autosave. Keep the endpoint private, and set it next to nginx's files, reloads and control API."
minutes: 35
objectives:
  - "Read Caddy's JSON configuration: apps, the http app's servers, routes with match and handle, and @id"
  - "Read any part of the running configuration with GET /config/ and /id/"
  - "Change it with PATCH, POST, PUT and DELETE, and know that each change is a full, graceful reload inside the process"
  - "See a change that cannot start roll back with a 400, and guard concurrent changes with ETag and If-Match"
  - "Replace the configuration with POST /load, and know that caddy reload does exactly that"
  - "Know what autosave and --resume do, why a restart from the file loses API changes, and how to keep the endpoint private"
  - "Compare all of this with nginx's files, reload, control API (1.31.5) and NGINX Plus's API"
sources:
  - title: "Caddy: API"
    url: https://caddyserver.com/docs/api
  - title: "Caddy: Architecture"
    url: https://caddyserver.com/docs/architecture
  - title: "Caddy: Command line (run --resume, reload)"
    url: https://caddyserver.com/docs/command-line
  - title: "Caddy: Global options (admin, persist_config, grace_period)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy source: caddyhttp/routes.go (routes, match, handle, terminal, group)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/modules/caddyhttp/routes.go
  - title: "Caddy source: admin.go (the Host check, the ETag, error bodies)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/admin.go
---

## The configuration Caddy runs

[The last lesson](the-caddyfile) used `caddy adapt` to see the JSON a Caddyfile becomes. Caddy can also be given JSON directly, and everything the API changes is that JSON. A small one, with two routes and two back ends ready:

```sh runnable
nlab backends 2
tee ~/lab/caddy.json > /dev/null <<'EOF'
{
  "apps": {
    "http": {
      "servers": {
        "lab": {
          "listen": [":8380"],
          "routes": [
            {
              "@id": "hello",
              "match": [{"path": ["/hello"]}],
              "handle": [{"handler": "static_response", "body": "hello, version 1"}]
            },
            {
              "@id": "api",
              "match": [{"path": ["/api/*"]}],
              "handle": [
                {"handler": "rewrite", "strip_path_prefix": "/api"},
                {
                  "handler": "reverse_proxy",
                  "load_balancing": {"selection_policy": {"policy": "round_robin"}},
                  "upstreams": [{"dial": "127.0.0.1:8081"}]
                }
              ]
            }
          ]
        }
      }
    }
  }
}
EOF
nlab start caddy ~/lab/caddy.json
```

- **`apps`** holds Caddy's apps, each a module that runs: `http` here; `tls` (certificates) and `pki` (the local CA) appear when a configuration needs them. Beside `apps`, the top level can hold `admin`, `logging` and `storage`.
- **`servers`** is a map of HTTP servers by any name you like; the Caddyfile adapter names them `srv0`, `srv1`. **`listen`** is the server's addresses: the `listen` of nginx, but one list for the whole server.
- **`routes`** is a list. Each route has **`match`**, a list of matcher sets ("Each matcher set is OR'ed, but matchers within a set are AND'ed together"), and **`handle`**, a list of handlers chained "in a middleware fashion: requests flow from the first handler to the last". A route with no `match` matches every request. All routes that match run, in order, until a handler writes a response; a route with `"terminal": true` stops the list, and `"group"` makes routes exclusive, as the last lesson saw `handle` do.
- **`static_response`** is what `respond` becomes. **`rewrite`** with **`strip_path_prefix`** is `handle_path`'s rewrite. **`reverse_proxy`** has its `upstreams` as objects with a **`dial`** address, and its policy under `load_balancing`.
- **`"@id"`** names an object, so the API can reach it as `/id/hello` instead of by its full path.

`nlab start` saw a name ending in `.json` and ran `caddy run --config` without an adapter.

```console runnable
$ curl -sS -m 10 -w '\n' http://127.0.0.1:8380/hello
hello, version 1
$ curl -sS -m 10 http://127.0.0.1:8380/api/orders | jq -c '{app, path}'
{"app":"app1","path":"/orders"}
```

## Reading it: GET

Any path under **`/config/`** reads that part of the running configuration, and **`/id/NAME`** reads the object with that `@id`:

```console runnable
$ curl -sS -m 10 localhost:2019/config/apps/http/servers/lab/listen
[":8380"]
$ curl -sS -m 10 localhost:2019/config/apps/http/servers/lab/routes/1/handle/1/upstreams
[{"dial":"127.0.0.1:8081"}]
$ curl -sS -m 10 localhost:2019/id/hello
{"@id":"hello","handle":[{"body":"hello, version 1","handler":"static_response"}],"match":[{"path":["/hello"]}]}
```
<!-- capture: the three answers; keys come back sorted -->

- The path after `/config/` follows the JSON: object keys by name, list items by their index from 0. `routes/1/handle/1` is the second route's second handler, the `reverse_proxy`.
- Caddy answers with compact JSON, its keys in sorted order, not your file's layout or order.
- `/id/hello` went straight to the first route.

## Changing one value: PATCH

**`PATCH`** "strictly replaces an existing value or array element". The body is the new value, as JSON: a string keeps its quotes.

```console runnable
$ curl -sS -m 10 -X PATCH -H 'Content-Type: application/json' -d '"hello, version 2"' -w '%{http_code}\n' localhost:2019/id/hello/handle/0/body
200
$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8380/hello 2>/dev/null)" = "hello, version 2" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '\n' http://127.0.0.1:8380/hello
hello, version 2
```

- **`-X PATCH`** is the method; **`-H 'Content-Type: application/json'`** is required: without it Caddy refuses the change with a 400, because curl's `-d` sends a form type by default.
- **`200`** with an empty body is success. The loop then checks the new answer with a bound, as after any reload in this course.
- No file changed, and no signal was sent: `~/lab/caddy.json` still says version 1.

What happened inside is not a small edit. Caddy took the whole configuration with the new value in it, built and provisioned every module, started the new servers on the listening sockets it already held, and shut the old ones down gracefully: a reload, done inside one process. "If the new config fails for any reason, the old config is rolled back into place without downtime." The global option `grace_period` bounds how long old connections may take; "By default, the grace period is eternal". So one API call is cheap for a person and not free for the server: it is not meant for thousands of changes a second.

## Adding and removing: POST, PUT and DELETE

On a list, **`POST`** "appends". Give the API route a second upstream:

```console runnable
$ curl -sS -m 10 -X POST -H 'Content-Type: application/json' -d '{"dial": "127.0.0.1:8082"}' -w '%{http_code}\n' localhost:2019/id/api/handle/1/upstreams
200
$ curl -sS -m 10 localhost:2019/id/api/handle/1/upstreams
[{"dial":"127.0.0.1:8081"},{"dial":"127.0.0.1:8082"}]
$ for i in 1 2 3 4; do curl -sS -m 10 http://127.0.0.1:8380/api/ | jq -r .app; done | sort | uniq -c
      2 app1
      2 app2
```

Round robin now alternates between the two, and nothing was restarted. The other two methods:

- **`PUT`** on a list index "inserts" there (`PUT .../upstreams/0` puts a new upstream first); on an object it "strictly creates a new value" and fails if the key exists.
- **`DELETE`** removes the value at the path.

```console runnable
$ curl -sS -m 10 -X DELETE -w '%{http_code}\n' localhost:2019/id/api/handle/1/upstreams/1
200
$ curl -sS -m 10 localhost:2019/id/api/handle/1/upstreams
[{"dial":"127.0.0.1:8081"}]
```

Taking a back end out of rotation is one `DELETE`, and putting it back one `POST`, with no file to edit; [the next lesson](reverse-proxy-in-caddy) shows the API's view of the upstreams themselves.

## A change Caddy refuses

Ask the server to listen on port 80 as well, which nginx holds:

```console runnable
$ curl -sS -m 10 -X PATCH -H 'Content-Type: application/json' -d '[":8380", ":80"]' -w '%{http_code}\n' localhost:2019/config/apps/http/servers/lab/listen
{"error":"loading new config: http app module: start: listening on :80: listen tcp :80: bind: address already in use"}
400
$ curl -sS -m 10 localhost:2019/config/apps/http/servers/lab/listen
[":8380"]
$ curl -sS -m 10 -w '\n' http://127.0.0.1:8380/hello
hello, version 2
```
<!-- capture: the error text (address already in use, or permission denied) and the 400 -->

The answer is **`400`** with a JSON body whose **`error`** says why; the configuration in memory is still the old one, and the server never stopped answering. Any change goes in completely or not at all.

## Two writers at once: ETag and If-Match

Two deploy scripts that read the configuration, change it and write it back can overwrite each other's work. Every `GET` under `/config/` returns an **`Etag`** header, a hash of what it read; a change sent with **`If-Match`** set to that value is applied only if the configuration has not changed since:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null localhost:2019/config/ | tr -d '\r' | grep -i '^etag'
Etag: "/config/ 6e1d2a9f4c3b8a75"
$ tag=$(curl -sS -m 10 -D - -o /dev/null localhost:2019/config/ | tr -d '\r' | sed -n 's/^[Ee][Tt]ag: //p')
$ curl -sS -m 10 -X PATCH -H 'Content-Type: application/json' -H "If-Match: $tag" -d '"hello, version 3"' -w '%{http_code}\n' localhost:2019/id/hello/handle/0/body
200
$ curl -sS -m 10 -X PATCH -H 'Content-Type: application/json' -H "If-Match: $tag" -d '"hello, version 4"' -w '%{http_code}\n' localhost:2019/id/hello/handle/0/body
{"error":"If-Match header did not match current config hash"}
412
```
<!-- capture: the ETag's form (the path, a space, a hex hash) and the 412 error text -->

- The ETag is the path read and a hash of its content, in quotes. `sed -n 's/^[Ee][Tt]ag: //p'` keeps the value whatever the header's case.
- The first `PATCH` carried the current tag and went through. The second carried the same tag, which no longer matches the changed configuration: **`412 Precondition Failed`**, and nothing changed. The API's advice: on a 412, read again and repeat, "or give up after too many attempts".

## Replacing everything: POST /load

**`POST /load`** "Sets Caddy's configuration, overriding any previous configuration". The body's `Content-Type` names its format: JSON, or with **`text/caddyfile`** a Caddyfile that Caddy adapts itself:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    respond /hello "hello from a Caddyfile"
}
EOF
```

```console runnable
$ curl -sS -m 10 -X POST -H 'Content-Type: text/caddyfile' --data-binary @/home/learner/lab/Caddyfile -w '\n%{http_code}\n' localhost:2019/load
[{"file":"Caddyfile","line":2,"message":"Caddyfile input is not formatted; run 'caddy fmt --overwrite' to fix inconsistencies"}]
200
$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8380/hello 2>/dev/null)" = "hello from a Caddyfile" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '\n' http://127.0.0.1:8380/hello
hello from a Caddyfile
$ curl -sS -m 10 localhost:2019/config/apps/http/servers | jq -r 'keys[]'
srv0
```
<!-- capture: the warnings array in the body (file name and line) before the 200 -->

- **`--data-binary @FILE`** sends the file as it is. `-d @FILE` would strip its newlines, and a Caddyfile without newlines is one long line.
- **`200`** is success. The body carries the adapter's **warnings** as a JSON list, here the formatting one from the spaces this course types; a formatted file gets an empty body.
- The whole configuration was replaced: the server is `srv0` now, and the `@id`s `hello` and `api` are gone with the old document.
- "If the new config is the same as the current one, no reload will occur"; the header `Cache-Control: must-revalidate` forces one.

This is all `caddy reload` does: "the same effect as POSTing a document to the /load endpoint", after adapting the file on its own side. `caddy stop` is `POST /stop`. Every Caddy command that changes a running server goes through this API.

## The file, the memory and the autosave

Since the start of this lesson, the running configuration and `~/lab/caddy.json` have parted ways. Caddy keeps a copy of whatever it runs:

```console runnable
$ jq -c '.apps.http.servers | keys' ~/.config/caddy/autosave.json
["srv0"]
$ nlab start caddy ~/lab/caddy.json
caddy runs /home/learner/lab/caddy.json, listening on 2019 8380
$ curl -sS -m 10 -w '\n' http://127.0.0.1:8380/hello
hello, version 1
```

- **`~/.config/caddy/autosave.json`** holds the last configuration loaded, written after every successful change ("By default, the config is persisted"; the global option `persist_config off` stops it).
- **A restart reads the file it is given**: `nlab start` ran `caddy run --config ~/lab/caddy.json`, and version 1 is back, with one upstream. Every change made through the API is gone.
- **`caddy run --resume`** "uses the last loaded configuration that was autosaved, overriding the --config flag (if present)". With it, a restart comes back as it was.

So pick one source of truth and stick to it. Either the file is the truth: change the file and apply it with `caddy reload`, and use the API only to read. Or the API is the truth: a deploy tool changes the running configuration, and Caddy runs with `--resume`. Mixing the two is how a change made at 2 a.m. disappears at the next restart. (`caddy run --watch` reloads the file whenever it changes, for development.)

## Keeping the endpoint private

The admin API has **no authentication**. Whoever can reach it can read every setting, load any configuration, and stop the server. The defaults keep it close:

- It listens on **`localhost:2019`**, the loopback interface only. Any local user or process can still reach it.
- It **checks the `Host` header** against the address it listens on, so a web page that tricks a browser into calling it through another name, a DNS rebinding attack, is refused:

```console runnable
$ curl -sS -m 10 -H 'Host: example.test' -w '%{http_code}\n' localhost:2019/config/
{"error":"host not allowed: example.test"}
403
```

To narrow it further, the global `admin` option takes:

- **`admin unix//run/caddy-admin.sock`**: a Unix socket, "allowing access control via file permissions"; `curl --unix-socket` talks to it, and `caddy reload --address` points the commands at it.
- **`admin off`**: no API at all. Then `caddy reload` cannot work either; every change is a restart.
- `origins` and `enforce_origin` to allow other `Host`s and check the `Origin` header too. Never `admin 0.0.0.0:2019` on a machine others can reach.

## Next to nginx

| | nginx | Caddy |
| --- | --- | --- |
| What runs | what the master read from the files at its last start or reload | the JSON in memory; a file is only where it started |
| Change one value | edit the file, `nginx -t`, reload | `PATCH` the value's path |
| Apply a changed file | `nginx -s reload`, a signal that returns at once; or the control API's `PATCH /1/control/config` (1.31.5), which re-reads the files and answers with the result | `caddy reload`, which is `POST /load`, and answers with the result |
| Inside a reload | a new set of workers; the old ones finish their connections and exit | new servers in the same process on the same sockets; the old ones shut down gracefully |
| A change that fails | the old configuration keeps running; the reason is in the error log (or the control API's answer) | the old configuration keeps running; the reason is in the 400 |
| Two writers at once | nothing stops them | `ETag` and `If-Match` |
| Change an upstream group without a reload | NGINX Plus only, with [`ngx_http_api_module`](https://nginx.org/en/docs/http/ngx_http_api_module.html) and a `zone`; in open source, `resolve` re-reads DNS | a `POST` or `DELETE` on `upstreams`, which is a graceful reload inside, or `dynamic` upstreams |
| Endpoint | control API: a Unix socket or port given with `-l`, no authentication | `localhost:2019` with a `Host` check, a Unix socket, or off; no authentication |

The difference is in where the truth lives. nginx's configuration is its files: version them, review them, test them with `nginx -t` ([[config-management-and-testing]]), and the running server is always what the files said at the last reload. [[reloads-and-upgrades]] showed the price, old workers that drain, and the control API that answers a deploy script with a result. Caddy's configuration is a document in a running process: tools can change one value without writing a file, which is how Caddy serves as a building block for other programs, and the cost is that the file in Git and the server can differ unless you choose, as above, which one is the truth.

```mistakes
- **Leaving out `Content-Type: application/json`.** Caddy refuses the change with a 400; curl's `-d` sends a form type.
- **`-d @Caddyfile` for `/load`.** It strips the newlines; use `--data-binary`.
- **`PATCH` on a value that does not exist.** It only replaces; create with `POST` or `PUT`.
- **Changing through the API, then restarting from the file.** The changes are gone; reload from the file, or run with `--resume`.
- **Treating a `PATCH` as cheap.** Each one is a complete, graceful reload; per-request decisions belong in the configuration (matchers, on-demand TLS, dynamic upstreams), not in API calls.
- **Opening port 2019 to the network.** The API has no authentication; keep it on loopback or a Unix socket.
```

## Practice

```quiz
id: ja-method
question: "Which method adds a third upstream to the end of a reverse_proxy's `upstreams` list?"
options:
  - "PATCH on .../upstreams"
  - text: "POST on .../upstreams, which appends to a list"
    correct: true
  - "PUT on .../upstreams"
  - "POST on /load with only the new upstream"
explain: "PATCH replaces, PUT on an index inserts, and /load would replace the whole configuration with just that."
```

```quiz
id: ja-refused
question: "A PATCH asks Caddy to listen on a port another program holds. What happens?"
options:
  - "Caddy stops and must be restarted"
  - "The port is skipped and the rest applied"
  - text: "The API answers 400 with the reason, and the old configuration keeps running"
    correct: true
  - "The API answers 200 and the error goes to the log"
explain: "A change is applied completely or rolled back without downtime."
```

```quiz
id: ja-ifmatch
question: "What is the ETag and If-Match pair for?"
options:
  - "Caching the configuration in a browser"
  - text: "Applying a change only if the configuration has not changed since it was read, so two writers cannot overwrite each other"
    correct: true
  - "Authenticating the client"
  - "Choosing between JSON and Caddyfile"
explain: "A stale tag gets 412 Precondition Failed; read again and retry."
```

```quiz
id: ja-restart
question: "An upstream was added through the API. Then Caddy is restarted with `caddy run --config caddy.json`. Is the upstream there?"
options:
  - "Yes, the API wrote it into caddy.json"
  - text: "No; the file was never changed. It is in autosave.json, which only `caddy run --resume` loads"
    correct: true
  - "Yes, Caddy always loads autosave.json first"
  - "No, and it is gone from autosave.json too"
explain: "Choose one source of truth: the file with caddy reload, or the API with --resume."
```

```quiz
id: ja-nginx
question: "What in nginx comes closest to `POST .../upstreams` changing a group with no reload of the files?"
options:
  - "The control API's PATCH /1/control/config (1.31.5)"
  - text: "NGINX Plus's ngx_http_api_module, which changes servers in a group with a zone; open source has nothing like it"
    correct: true
  - "nginx -s reload"
  - "proxy_next_upstream"
explain: "The control API re-reads the files, as a reload does. The resolve parameter only follows DNS."
```

```quiz
id: ja-host
question: "Why does `curl -H 'Host: example.test' localhost:2019/config/` get 403?"
options:
  - "The admin API needs a password"
  - "example.test is not in /etc/hosts"
  - text: "The API checks that the Host header names the address it listens on, so a browser led there by another name (DNS rebinding) is refused"
    correct: true
  - "GET is not allowed on /config/"
explain: "The check is not authentication: any local process that sends the right Host gets in."
```

```task
id: ja-patch
title: Change a running Caddy through its API only
goal: |
  The setup started Caddy from `/home/learner/lab/caddy.json`, the configuration of this lesson: `/hello` answers `hello, version 1`, and `/api/*` goes to app1 with round robin. app1 and app2 run.

  Using **only the admin API** on `localhost:2019`, with no change to the file and no restart:

  - make `/hello` answer `hello, version 2`;
  - add `127.0.0.1:8082` to the API route's upstreams, after `127.0.0.1:8081`, so the API is answered by app1 and app2 in turn.
hints:
  - "`curl -sS localhost:2019/id/hello` and `curl -sS localhost:2019/id/api` show the two routes."
  - "`PATCH` `/id/hello/handle/0/body` with the JSON string `\"hello, version 2\"`, and `-H 'Content-Type: application/json'`."
  - "`POST` `{\"dial\": \"127.0.0.1:8082\"}` to `/id/api/handle/1/upstreams` to append."
setup: |
  nlab backends 2 > /dev/null
  cat > /home/learner/lab/caddy.json <<'EOF'
  {
    "apps": {
      "http": {
        "servers": {
          "lab": {
            "listen": [":8380"],
            "routes": [
              {
                "@id": "hello",
                "match": [{"path": ["/hello"]}],
                "handle": [{"handler": "static_response", "body": "hello, version 1"}]
              },
              {
                "@id": "api",
                "match": [{"path": ["/api/*"]}],
                "handle": [
                  {"handler": "rewrite", "strip_path_prefix": "/api"},
                  {
                    "handler": "reverse_proxy",
                    "load_balancing": {"selection_policy": {"policy": "round_robin"}},
                    "upstreams": [{"dial": "127.0.0.1:8081"}]
                  }
                ]
              }
            ]
          }
        }
      }
    }
  }
  EOF
  cp /home/learner/lab/caddy.json /home/learner/lab/.caddy.json.orig
  nlab start caddy /home/learner/lab/caddy.json > /dev/null
  cp /var/lib/nlab/run/caddy.pid /home/learner/lab/.caddy-at-setup
checks:
  - name: /hello answers version 2
    run: |
      curl -sS -m 10 http://127.0.0.1:8380/hello 2>&1
    expect: hello, version 2
    within: 30
  - name: The API route has both upstreams, in order
    run: |
      curl -sS -m 10 localhost:2019/id/api/handle/1/upstreams 2>&1 | jq -r '[.[].dial] | join(" ")' 2>&1
    expect: 127.0.0.1:8081 127.0.0.1:8082
    within: 30
  - name: app1 and app2 both answer the API
    run: |
      for i in 1 2 3 4; do curl -sS -m 10 http://127.0.0.1:8380/api/ 2>&1 | jq -r '.app' 2>&1; done | sort -u | paste -sd ' ' -
    expect: app1 app2
    within: 30
  - name: Done through the API, with the file unchanged and no restart
    run: |
      if ! cmp -s /var/lib/nlab/run/caddy.pid /home/learner/lab/.caddy-at-setup; then echo "Caddy was started again"; elif ! cmp -s /home/learner/lab/caddy.json /home/learner/lab/.caddy.json.orig; then echo "caddy.json was changed"; else echo "API only"; fi
    expect: API only
solution: |
  curl -sS -m 10 -X PATCH -H 'Content-Type: application/json' -d '"hello, version 2"' localhost:2019/id/hello/handle/0/body
  curl -sS -m 10 -X POST -H 'Content-Type: application/json' -d '{"dial": "127.0.0.1:8082"}' localhost:2019/id/api/handle/1/upstreams
```
