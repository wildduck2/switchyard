---
id: satisfy-and-limit-except
title: "Combining checks: satisfy and limit_except"
summary: "A location can check the address and a password at once, and satisfy decides whether a client needs both or either. Run the same six requests under satisfy any and satisfy all and explain every 200, 401 and 403 from the order of the access phase, see what $remote_user is worth when the address alone let a client in, then use limit_except to keep reads open and put rules only on writes, and know what it cannot do."
minutes: 35
objectives:
  - "Combine `allow`/`deny` with `auth_basic` and choose between `satisfy all` and `satisfy any`"
  - "Predict the status code of a combined check from the order of the access handlers and the rule that 401 beats 403 under `satisfy any`"
  - "Limit methods with `limit_except`, knowing that `GET` brings `HEAD`, that refused methods get 403 or 401 and not 405, and which directives work inside it"
  - "Know why `auth_request` cannot go in `limit_except`, and the way around it"
sources:
  - title: "nginx: satisfy (core module)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#satisfy
  - title: "nginx: limit_except (core module)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_except
  - title: "nginx: ngx_http_access_module"
    url: https://nginx.org/en/docs/http/ngx_http_access_module.html
  - title: "nginx: ngx_http_auth_basic_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_basic_module.html
  - title: "nginx: ngx_http_auth_request_module"
    url: https://nginx.org/en/docs/http/ngx_http_auth_request_module.html
  - title: "nginx development guide: HTTP phases"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_phases
  - title: "nginx source: src/http/ngx_http_core_module.c (the access phase, limit_except)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "nginx source: auto/modules (the order the access handlers are registered in)"
    url: https://github.com/nginx/nginx/blob/master/auto/modules
---

## Address and password together

The last two lessons each had one kind of check. A location can have several: `allow` and `deny`, `auth_basic`, `auth_request` (the next lesson), and in NGINX Plus `auth_jwt` and `auth_oidc`. They all run in the access phase, and the core module's [`satisfy`](https://nginx.org/en/docs/http/ngx_http_core_module.html#satisfy) says how their answers combine:

| Syntax | Default | Context |
| --- | --- | --- |
| `satisfy all \| any;` | `satisfy all;` | `http`, `server`, `location` |

It "Allows access if all (`all`) or at least one (`any`) of the ngx_http_access_module, ngx_http_auth_basic_module, ngx_http_auth_request_module, ngx_http_auth_jwt_module (1.13.10), or ngx_http_auth_oidc_module (1.27.4) modules allow access." The page's example is the common case, an office that needs no password while everyone else does:

```nginx
location / {
    satisfy any;

    allow 192.168.1.0/32;
    deny  all;

    auth_basic           "closed site";
    auth_basic_user_file conf/htpasswd;
}
```

Each lesson starts with an empty lab, so make the password file and the site again:

```console runnable
$ printf '%s\n' lab-pass | sudo htpasswd -i -c /etc/nginx/lab.htpasswd alice; sudo chown root:nginx /etc/nginx/lab.htpasswd; sudo chmod 640 /etc/nginx/lab.htpasswd; mkdir -p ~/lab/admin; echo admin > ~/lab/admin/index.html
Adding password for user alice
```

```sh runnable
sudo tee /etc/nginx/conf.d/admin.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name admin.example.test;
    root /home/learner/lab/admin;

    satisfy any;

    allow 127.0.0.1;
    deny  all;

    auth_basic           "lab admin";
    auth_basic_user_file lab.htpasswd;
}
EOF
```

- **`satisfy any;`**: one passing check is enough.
- **`allow 127.0.0.1; deny all;`**: the "office" is 127.0.0.1.
- **`auth_basic`** with the file from [the last lesson](basic-auth): everyone else needs alice's password.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://admin.example.test/ 2>/dev/null | grep -q '^admin' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for ip in 127.0.0.1 127.0.0.2; do printf '%s %-15s %s\n' $ip none "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://admin.example.test/)"; for cred in alice:nope alice:lab-pass; do printf '%s %-15s %s\n' $ip $cred "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip -u $cred http://admin.example.test/)"; done; done
127.0.0.1 none            200
127.0.0.1 alice:nope      200
127.0.0.1 alice:lab-pass  200
127.0.0.2 none            401
127.0.0.2 alice:nope      401
127.0.0.2 alice:lab-pass  200
```
<!-- capture: the six codes under satisfy any -->

- **The loop** makes six requests: from each address one with no credentials, then one with a wrong password and one with the right one.
- **127.0.0.1, every time 200**: the address passed, and nothing else was asked. Not even a wrong password counts against it.
- **127.0.0.2 with no password or a wrong one: 401**, not 403, although `deny all` refused the address too. The browser gets a password prompt, which is what an outsider needs.
- **127.0.0.2 with alice's password: 200.**

## Why those codes

The access phase runs its handlers in a fixed order, set when nginx is built: `auto/modules` lists `auth_request`, `auth_basic` and the access module in that order, and the phase runs its handlers last-registered first. So the access module checks first, then `auth_basic`, then `auth_request`. What happens after each answer depends on `satisfy`:

- **`satisfy all`**: each check must pass. The first one that fails ends the phase, with its code. Under `all`, an outsider is turned away by `deny` before the password is even read.
- **`satisfy any`**: the first check that passes ends the phase, and the request goes on, so for 127.0.0.1 the password was never looked at. When a check fails, nginx remembers its code and tries the next. If none passes, the answer is the remembered code, and **401 wins over 403**: an outsider is told to log in, not that it is forbidden. A pass also removes any `WWW-Authenticate` header an earlier failure had added.

`auth_delay`, from the last lesson, applies to the final 401 in both modes. The development guide describes the same two steps: in the access phase "By default the client must pass the authorization check of all handlers", and the post-access phase is where "`satisfy any`" is settled: "If some access phase handlers denied access and none explicitly allowed it, the request is finalized."

### What $remote_user is worth under satisfy any

127.0.0.1 got in with `alice:nope`. Look at the log:

```console runnable
$ curl -sS -m 10 -o /dev/null -u alice:nope http://admin.example.test/; tail -n 1 /var/log/nginx/access.log
127.0.0.1 - alice [16/Nov/2026:10:20:00 +0000] "GET / HTTP/1.1" 200 6 "-" "curl/8.18.0" "-"
```
<!-- capture: alice on a 200 with a wrong password -->

A 200 with the user `alice`, and the password was wrong. The address let the request in and nobody checked the header, but `$remote_user` still decodes it. Under `satisfy any`, neither the status nor `$remote_user` says that a password was checked. If a back end needs to know who the user is, give it a name only from a check that ran, or keep the two kinds of client in different locations.

## satisfy all

```console runnable
$ sudo sed -i 's/satisfy any;/satisfy all;/' /etc/nginx/conf.d/admin.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://admin.example.test/ 2>/dev/null | grep -qx 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for ip in 127.0.0.1 127.0.0.2; do printf '%s %-15s %s\n' $ip none "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip http://admin.example.test/)"; for cred in alice:nope alice:lab-pass; do printf '%s %-15s %s\n' $ip $cred "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface $ip -u $cred http://admin.example.test/)"; done; done; tail -n 1 /var/log/nginx/error.log
127.0.0.1 none            401
127.0.0.1 alice:nope      401
127.0.0.1 alice:lab-pass  200
127.0.0.2 none            403
127.0.0.2 alice:nope      403
127.0.0.2 alice:lab-pass  403
2026/11/16 10:21:00 [error] 2412#2412: *62 access forbidden by rule, client: 127.0.0.2, server: admin.example.test, request: "GET / HTTP/1.1", host: "admin.example.test"
```
<!-- capture: the six codes under satisfy all, and the last error line -->

- **127.0.0.1** now needs the password too: both checks must pass.
- **127.0.0.2 gets 403 whatever it sends**: the access module runs first and refuses it, so `auth_basic` never runs and the password is never read.
- **`access forbidden by rule`**: under `satisfy all` the access module logs every refusal. Under `satisfy any` it does not, since another check may still let the client in; a final 403 is logged as the same line in the post-access phase instead.

`satisfy all` is "only the office, and only with a password": a second factor of a kind, the network plus a secret. `satisfy any` is "the office, or anyone with a password". `satisfy` is inherited like other core directives, so set it next to the checks it combines.

## Rules for some methods: limit_except

| Syntax | Default | Context |
| --- | --- | --- |
| `limit_except method ... { ... }` | none | `location` |

[`limit_except`](https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_except) "Limits allowed HTTP methods inside a location". The methods it lists are the ones it leaves alone; every other method gets the rules inside the block. The names are `GET`, `HEAD`, `POST`, `PUT`, `DELETE`, `MKCOL`, `COPY`, `MOVE`, `OPTIONS`, `PROPFIND`, `PROPPATCH`, `LOCK`, `UNLOCK` and `PATCH`, and "Allowing the GET method makes the HEAD method also allowed." Inside the block go the rules of the access module, `auth_basic` and, in NGINX Plus, `auth_jwt`.

Start one back end ([[upstreams-and-load-balancing]] introduced labapp) to see the methods that get through:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        limit_except GET {
            allow 127.0.0.1;
            deny  all;
        }
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`limit_except GET { ... }`**: GET and HEAD pass untouched; every other method meets the rules in the block.
- **`allow 127.0.0.1; deny all;`**: the other methods only from 127.0.0.1.
- **`proxy_pass`** stays in the location, outside the block: the block holds rules, and the content still comes from the location.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/items 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for m in GET POST PUT DELETE OPTIONS FOO; do printf '%-7s 127.0.0.2=%s 127.0.0.1=%s\n' $m "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X $m --interface 127.0.0.2 http://api.example.test/items)" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -X $m http://api.example.test/items)"; done; printf '%-7s 127.0.0.2=%s\n' HEAD "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' -I --interface 127.0.0.2 http://api.example.test/items)"
GET     127.0.0.2=200 127.0.0.1=200
POST    127.0.0.2=403 127.0.0.1=200
PUT     127.0.0.2=403 127.0.0.1=200
DELETE  127.0.0.2=403 127.0.0.1=200
OPTIONS 127.0.0.2=403 127.0.0.1=200
FOO     127.0.0.2=403 127.0.0.1=501
HEAD    127.0.0.2=200
```
<!-- capture: the thirteen codes -->

- **`-X METHOD`** sends that method. HEAD gets its own request with `-I`: with `-X HEAD`, curl would wait for a body that never comes.
- **GET and HEAD** pass from anywhere.
- **Every other method from 127.0.0.2: 403**, `FOO` included: a method nginx does not know is treated as not allowed, so a made-up method cannot slip past the list.
- **From 127.0.0.1** they all pass. The 501 for `FOO` comes from labapp, not nginx: nginx let the method through, and the back end does not implement it.

Three things `limit_except` is not:

- **It does not answer 405.** A refused method gets the 403 or 401 of the rules inside, and `nginx -t` would not stop a block with no rules at all, which refuses nothing. If clients should see `405 Method Not Allowed`, check the method in the rewrite phase, where a `return` answers before the access phase: `if ($request_method !~ ^(GET|HEAD)$) { return 405; }`, with `add_header Allow "GET, HEAD" always;` to say which methods are allowed.
- **It does not take `auth_request`.** That directive's contexts are `http`, `server` and `location`, so an auth service cannot be asked only for writes. Ask it for every request and let it decide by method: the next lesson passes `X-Original-Method` to it for that.
- **It does not take every method name.** `limit_except FOO { ... }` is `invalid method "FOO"`; the list above is all there is.

## Passwords for writes only

The same block with a password instead of an address, and `satisfy` inherited from the location into it:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    location / {
        satisfy any;
        limit_except GET {
            allow 127.0.0.1;
            deny  all;
            auth_basic           "writers";
            auth_basic_user_file lab.htpasswd;
        }
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

The `limit_except` block is a nested configuration level: it inherits from its location like a nested location does, `satisfy any` included, although `satisfy` itself may not be written inside it. So writes need the office address or alice's password, and reads need neither:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST --interface 127.0.0.2 http://api.example.test/items 2>/dev/null | grep -qx 401 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.2 http://api.example.test/items | jq -r .method; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -X POST --interface 127.0.0.2 http://api.example.test/items; curl -sS -m 10 -X POST -d 'name=bolt' -u alice:lab-pass --interface 127.0.0.2 http://api.example.test/items | jq -c '{method, auth: .headers.Authorization}'; curl -sS -m 10 -X POST http://api.example.test/items | jq -r .method
GET
401
{"method":"POST","auth":"Basic YWxpY2U6bGFiLXBhc3M="}
POST
```
<!-- capture: GET, 401, the POST with alice's Authorization header reaching app1, POST from 127.0.0.1 -->

- **`jq -r .method`** prints the method labapp received.
- **`jq -c '{method, auth: .headers.Authorization}'`** builds a small object from labapp's answer: the method and the `Authorization` header as app1 received it.
- **The header arrived at app1**: alice's password, base64, as the last lesson warned. Add `proxy_set_header Authorization "";` in the location when the back end has no use for it.

```mistakes
- **Expecting `satisfy any` to need both.** It needs one: the office gets in with no password, and anyone with a password gets in from anywhere.
- **Trusting `$remote_user` under `satisfy any`.** A client the address let in can send any name, with any password.
- **Reading 403 as "wrong password".** Under `satisfy all` the address check runs first; a refused address gets 403 before the password is read.
- **`limit_except GET POST { }` with nothing inside.** No rule refuses anything; write `deny all;` in it.
- **Expecting 405 from `limit_except`.** It answers with the rules' 403 or 401.
- **Putting `auth_request` in `limit_except`.** It is not allowed there; send the method to the auth service.
```

## Practice

```quiz
id: sl-any-codes
question: "Under `satisfy any` with `allow 192.0.2.0/24; deny all;` and `auth_basic`, a client at 198.51.100.4 sends no password. What does it get?"
options:
  - "403, from `deny all`"
  - text: "401 with a `WWW-Authenticate` challenge: under `satisfy any`, 401 wins over 403"
    correct: true
  - "200: one of the two checks has no opinion"
  - "500"
explain: "Every check failed; nginx answers with the 401, so the client can still log in."
```

```quiz
id: sl-all-order
question: "Under `satisfy all` with the same two checks, the client at 198.51.100.4 sends the right password. What does it get?"
options:
  - "200: the password is right"
  - "401"
  - text: "403: the access module runs first and its refusal ends the phase"
    correct: true
  - "403 after a 401 challenge"
explain: "The address check comes first and the password is never read."
```

```quiz
id: sl-remote-user
question: "Under `satisfy any`, a client in the allowed network sends `-u alice:wrong`. What do the status and `$remote_user` show?"
options:
  - "401 and `alice`"
  - text: "200 and `alice`, though the password was never checked"
    correct: true
  - "200 and an empty user"
  - "403 and `alice`"
explain: "The address passed first; `$remote_user` just decodes the header."
```

```quiz
id: sl-head
question: "`limit_except GET { deny all; }` is in a location. Which methods pass? Choose all that apply."
options:
  - text: "GET"
    correct: true
  - text: "HEAD"
    correct: true
  - "OPTIONS"
  - "Any method nginx does not know"
explain: "Allowing GET allows HEAD; everything else, unknown methods included, meets `deny all`."
```

```quiz
id: sl-405
question: "A refused method in `limit_except GET { deny all; }` gets which status?"
options:
  - "405 Method Not Allowed"
  - text: "403 Forbidden"
    correct: true
  - "501 Not Implemented"
  - "400 Bad Request"
explain: "The block holds access rules, and those answer 403 (or 401 for auth_basic)."
```

```quiz
id: sl-auth-request
question: "Why can't an auth service be asked only for writes with `limit_except GET { auth_request /auth; }`?"
options:
  - text: "`auth_request` is not allowed in `limit_except`; its contexts are http, server and location"
    correct: true
  - "Because subrequests are always GET"
  - "Because `auth_request` only works with `satisfy any`"
  - "It can; that is the usual way"
explain: "Ask the service for every request and pass it the method, so it can decide."
```

```task
id: sl-writers-task
title: Reads open, writes from the office or with a password
goal: |
  The setup started app1 on 127.0.0.1:8081, made `/etc/nginx/writers.htpasswd` with the user `writer` (password `lab-write`), and wrote `/etc/nginx/conf.d/catalog.conf`, which proxies `www.example.test` to app1 with no checks. Change it so that GET and HEAD stay open to everyone, and every other method passes only from 127.0.0.1, or from anywhere with writer's password. Reload when done.
hints:
  - "`limit_except GET { ... }` in the location, with `allow`, `deny all`, `auth_basic` and `auth_basic_user_file` inside."
  - "`satisfy any;` goes in the location, not in the block; the block inherits it."
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  [ -s /etc/nginx/writers.htpasswd ] || { printf '%s\n' lab-write | sudo htpasswd -i -c /etc/nginx/writers.htpasswd writer > /dev/null 2>&1; }
  sudo chown root:nginx /etc/nginx/writers.htpasswd
  sudo chmod 640 /etc/nginx/writers.htpasswd
  sudo tee /etc/nginx/conf.d/catalog.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A POST from 127.0.0.2 without a password is asked for one
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -X POST --interface 127.0.0.2 http://www.example.test/parts 2>&1
    expect: "401"
    within: 30
  - name: GET from 127.0.0.2 reaches app1
    run: curl -sS -m 10 --interface 127.0.0.2 http://www.example.test/parts 2>&1 | jq -r .method 2>&1
    expect: "GET"
  - name: A POST from 127.0.0.1 needs no password
    run: curl -sS -m 10 -X POST http://www.example.test/parts 2>&1 | jq -r .method 2>&1
    expect: "POST"
  - name: A DELETE from 127.0.0.2 with writer's password reaches app1
    run: curl -sS -m 10 -X DELETE -u writer:lab-write --interface 127.0.0.2 http://www.example.test/parts 2>&1 | jq -r .method 2>&1
    expect: "DELETE"
  - name: A PUT from 127.0.0.2 with a wrong password is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -X PUT -u writer:nope --interface 127.0.0.2 http://www.example.test/parts 2>&1
    expect: "401"
solution: |
  sudo tee /etc/nginx/conf.d/catalog.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          satisfy any;
          limit_except GET {
              allow 127.0.0.1;
              deny  all;
              auth_basic           "writers";
              auth_basic_user_file writers.htpasswd;
          }
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sl-both-task
title: The office and a password
goal: |
  The setup made `/home/learner/lab/task-vault/index.html` and `/etc/nginx/vault.htpasswd` with the user `keeper` (password `lab-vault`). Serve that directory for `static.example.test` in `/etc/nginx/conf.d/vault.conf` so that a client needs both: to come from 127.0.0.1 and to give keeper's password. Reload when done.
hints:
  - "`satisfy all` is the default, so the two kinds of check together are enough."
  - "From any other address the answer is 403, password or not."
setup: |
  mkdir -p /home/learner/lab/task-vault
  printf 'vault\n' > /home/learner/lab/task-vault/index.html
  [ -s /etc/nginx/vault.htpasswd ] || { printf '%s\n' lab-vault | sudo htpasswd -i -c /etc/nginx/vault.htpasswd keeper > /dev/null 2>&1; }
  sudo chown root:nginx /etc/nginx/vault.htpasswd
  sudo chmod 640 /etc/nginx/vault.htpasswd
checks:
  - name: 127.0.0.1 with keeper's password gets the page
    run: curl -sS -m 10 -u keeper:lab-vault http://static.example.test/ 2>&1
    expect: "vault"
    within: 30
  - name: 127.0.0.1 without a password is asked for one
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/ 2>&1
    expect: "401"
  - name: 127.0.0.2 with keeper's password is refused
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' -u keeper:lab-vault --interface 127.0.0.2 http://static.example.test/ 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/vault.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/task-vault;

      satisfy all;
      allow 127.0.0.1;
      deny  all;
      auth_basic           "vault";
      auth_basic_user_file vault.htpasswd;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
