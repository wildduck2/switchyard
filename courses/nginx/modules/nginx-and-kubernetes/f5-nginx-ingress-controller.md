---
id: f5-nginx-ingress-controller
title: "F5's NGINX Ingress Controller"
summary: "The other nginx controller, which is easy to confuse with ingress-nginx: F5's NGINX Ingress Controller, from the nginx/kubernetes-ingress repository, still maintained and at v5.7.1 with nginx 1.31.8. Its nginx.org annotations and what they become in nginx, its snippets, and its own resources: VirtualServer with routes, matches, splits, redirects and returns, VirtualServerRoute, TransportServer and Policy, with the policies that need NGINX Plus and their open-source alternatives. Last, how F5's migration guide maps ingress-nginx's annotations."
minutes: 35
objectives:
  - "Tell ingress-nginx and F5's NGINX Ingress Controller apart by repository, annotation prefix, resources and status"
  - "Say what common nginx.org annotations become in nginx, the default load-balancing method included"
  - "Read a VirtualServer's routes, matches, splits and actions, and write the nginx configuration that does the same"
  - "Name the Policy types that need NGINX Plus, and the open-source way to do the same job"
  - "Map ingress-nginx's rewrite, redirect, snippet and canary annotations to F5's controller"
sources:
  - title: "GitHub: nginx/kubernetes-ingress"
    url: https://github.com/nginx/kubernetes-ingress
  - title: "GitHub: nginx/kubernetes-ingress releases"
    url: https://github.com/nginx/kubernetes-ingress/releases
  - title: "NGINX Ingress Controller: Advanced configuration with annotations"
    url: https://docs.nginx.com/nginx-ingress-controller/configuration/ingress-resources/advanced-configuration-with-annotations/
  - title: "NGINX Ingress Controller: Advanced configuration with snippets"
    url: https://docs.nginx.com/nginx-ingress-controller/configuration/ingress-resources/advanced-configuration-with-snippets/
  - title: "NGINX Ingress Controller: VirtualServer and VirtualServerRoute resources"
    url: https://docs.nginx.com/nginx-ingress-controller/configuration/virtualserver-and-virtualserverroute-resources/
  - title: "NGINX Ingress Controller: Policy type reference"
    url: https://docs.nginx.com/nginx-ingress-controller/configuration/policy-resource/policy-reference/
  - title: "NGINX Ingress Controller: Migrate from Ingress-NGINX Controller"
    url: https://docs.nginx.com/nginx-ingress-controller/install/migrate-ingress-nginx/
  - title: "Google Open Source blog: The end of an era, transitioning away from ingress-nginx (2026-02-12)"
    url: https://opensource.googleblog.com/2026/02/the-end-of-an-era-transitioning-away-from-ingress-nginx.html
  - title: "nginx: the random directive"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#random
  - title: "nginx: the map module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
---

When ingress-nginx's retirement was announced, many people read that "the NGINX Ingress Controller" was going away. It was not. Two projects had almost the same name:

- **ingress-nginx**, the Kubernetes community's controller, which [the previous lesson](ingress-nginx-and-its-retirement) covered. It is retired.
- **NGINX Ingress Controller**, F5's controller, written by the team that makes nginx. Google's open-source blog said it "will continue to be maintained and available in both its Open Source and Commercial forms".

This lesson covers F5's controller. Here, "the NGINX Ingress Controller" or "NIC" always means F5's.

## Two projects, one name

| | ingress-nginx | NGINX Ingress Controller |
| --- | --- | --- |
| Repository | `kubernetes/ingress-nginx` | `nginx/kubernetes-ingress` |
| Made by | The Kubernetes community | F5 NGINX |
| Licence | Apache 2.0 | Apache 2.0 |
| Proxy | nginx with lua-nginx-module; the last release ships nginx 1.27.1 | Open-source nginx or NGINX Plus; v5.7.1 bundles nginx 1.31.8 |
| Annotations | `nginx.ingress.kubernetes.io/...` | `nginx.org/...`, and `nginx.com/...` for NGINX Plus only |
| Own resources | None: annotations and a ConfigMap | VirtualServer, VirtualServerRoute, TransportServer, Policy and more |
| Status | Archived on 2026-03-24; no more releases or fixes | Maintained; v5.7.1 on 2026-11-05, Helm chart 2.8.1 |

The annotation prefix is the fastest way to tell them apart in a manifest. In a cluster, the IngressClass says which controller handles each class: its controller field is `k8s.io/ingress-nginx` for ingress-nginx and `nginx.org/ingress-controller` for F5's.

Two notes on the right-hand column:

- **The releases.** F5 also publishes long-term-support builds named like `2026-lts-r10`, released alongside the regular versions. The LTS images are for NGINX Plus subscribers.
- **Plus.** NIC can run either edition. With NGINX Plus, some features are added and some resources gain fields; the `nginx.com/` annotations and a few policies, listed below, need it.

## Annotations

NIC reads standard Ingress resources, and, like ingress-nginx, it takes everything else from annotations. Here is the example from its annotations page, shortened:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: cafe-ingress-with-annotations
  annotations:
    nginx.org/proxy-connect-timeout: "30s"
    nginx.org/proxy-read-timeout: "20s"
    nginx.org/client-max-body-size: "4m"
    nginx.org/server-snippets: |
      location / {
        return 302 /coffee;
      }
spec:
  ingressClassName: nginx
  rules:
  - host: cafe.example.com
    http:
      paths:
      - path: /tea
        pathType: Prefix
        backend:
          service:
            name: tea-svc
            port:
              number: 80
      - path: /coffee
        pathType: Prefix
        backend:
          service:
            name: coffee-svc
            port:
              number: 80
```

Each annotation names the nginx directive it sets:

- **`nginx.org/proxy-connect-timeout: "30s"`** becomes `proxy_connect_timeout 30s;`. That is how long nginx waits to open a connection to a pod.
- **`nginx.org/proxy-read-timeout: "20s"`** becomes `proxy_read_timeout 20s;`. That is the longest gap nginx allows between two reads from the pod.
- **`nginx.org/client-max-body-size: "4m"`** becomes `client_max_body_size 4m;`. A larger request body gets 413.
- **`nginx.org/server-snippets`** pastes its text into the host's `server` block. Here it adds a `location /` that redirects to `/coffee`.

A few more annotations from the same page:

- **`nginx.org/lb-method`** sets the balancing method. The default is `"random two least_conn"`, not nginx's round robin: of two servers picked at random, nginx takes the one with fewer active connections ([[upstreams-and-load-balancing]]). `"round_robin"` gives the usual method.
- **`nginx.org/redirect-to-https`** (default `False`) redirects to https based on `X-Forwarded-Proto`. It is "useful when terminating SSL in a load balancer in front of" the controller.
- **`nginx.org/rewrite-target`** is the counterpart of ingress-nginx's annotation, and it is "mutually exclusive with `nginx.org/rewrites`", the older form.

Here is the Ingress above, by hand, for `www.example.test`, with app1 and app2 as `tea-svc` and app3 as `coffee-svc`. The Prefix paths are written as in [the first lesson](traffic-into-a-cluster):

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/cafe.conf > /dev/null <<'EOF'
# Ingress cafe-ingress-with-annotations, by hand
upstream tea-svc {
    random two least_conn;               # nginx.org/lb-method, the default
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
upstream coffee-svc {
    random two least_conn;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name www.example.test;

    proxy_connect_timeout 30s;           # nginx.org/proxy-connect-timeout
    proxy_read_timeout    20s;           # nginx.org/proxy-read-timeout
    client_max_body_size  4m;            # nginx.org/client-max-body-size
    proxy_set_header Host $host;

    location = /tea    { proxy_pass http://tea-svc; }
    location /tea/     { proxy_pass http://tea-svc; }
    location = /coffee { proxy_pass http://coffee-svc; }
    location /coffee/  { proxy_pass http://coffee-svc; }

    # nginx.org/server-snippets
    location / {
        return 302 /coffee;
    }
}
EOF
```

- **`random two least_conn;`**: the `random` method (since 1.15.1) with `two`, which picks two servers at random and then uses the given method between them; `least_conn` is also the default method. It is in open-source nginx.
- **The three directives at server level** apply to every location in the server, which is where these annotations put them.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ | grep -q 302 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test/
302 http://www.example.test/coffee
$ curl -sS -m 10 "http://www.example.test/tea/[1-20]" | jq -r .app | sort | uniq -c
     11 app1
      9 app2
```
<!-- capture: both app1 and app2 appear; the counts vary from run to run -->

- **`302 http://www.example.test/coffee`**: the snippet's `return 302 /coffee`. nginx turns the relative path into a full URL, with the host from the request.
- **`"http://www.example.test/tea/[1-20]"`**: curl's URL globbing makes twenty requests, `/tea/1` to `/tea/20`. `jq -r .app` prints which app answered each one.
- **Both apps answer.** With requests one at a time, no server has an active connection, so the random pick decides. The counts differ from run to run.

```console runnable
$ sudo rm /etc/nginx/conf.d/cafe.conf; sudo nginx -s reload
```

### Snippets

NIC has snippets too: `nginx.org/server-snippets` and `nginx.org/location-snippets` on an Ingress, and `server-snippets` and `location-snippets` fields in its own resources. Its docs say they are "disabled by default due to their complexity". An operator turns them on with the controller's `enable-snippets` command-line argument. The docs' warning is the same lesson as the previous one: "Snippets give access to NGINX configuration primitives, which are not validated by NGINX Ingress Controller", and a snippet could make nginx serve the TLS certificates and keys of every host. Turn them on only when everyone who can write an Ingress is trusted with the controller's files.

## VirtualServer

Annotations are strings on an object that was never designed for them. NIC's answer, years before the Gateway API, was its own resources, in the API group `k8s.nginx.org/v1`. A VirtualServer is one host, with typed fields for what Ingress needed annotations for:

```yaml
apiVersion: k8s.nginx.org/v1
kind: VirtualServer
metadata:
  name: cafe
spec:
  host: cafe.example.com
  tls:
    secret: cafe-secret
  upstreams:
  - name: tea
    service: tea-svc
    port: 80
  - name: coffee
    service: coffee-svc
    port: 80
  routes:
  - path: /tea
    action:
      pass: tea
  - path: /coffee
    matches:
    - conditions:
      - cookie: user
        value: john
      action:
        pass: coffee-future
    action:
      pass: coffee
  - path: =/green/tea
    action:
      pass: tea
  - path: ~ ^/decaf/.*\.jpg$
    action:
      pass: coffee
```

This is the docs' example, shortened, with the `/coffee` route taken from their matches example. That route passes to `coffee-future`, so a complete resource would also list a `coffee-future` upstream.

- **`host`**: the server name.
- **`tls.secret`**: the Secret with the certificate.
- **`upstreams`**: named groups. Each has a `name`, which must be a DNS label; a `service` in the same namespace and its `port`; and optional settings such as `lb-method`. If the Service does not exist, nginx "assumes zero endpoints and returns a 502".
- **`routes[].path`**: an nginx location path, with nginx's modifiers:
  - a prefix (`/tea`);
  - a prefix that stops the regex search (`^~/images/`);
  - an exact path (`=/green/tea`);
  - a case-sensitive regex (`~ ^/decaf/.*\.jpg$`) or a case-insensitive one (`~*`).

  A prefix is nginx's, not Ingress's: `/tea` also matches `/teapot`.
- **`action`**: exactly one of four fields:
  - **`pass`**: proxy to an upstream.
  - **`redirect`**: `url` (required, and it may use `${scheme}`, `${http_x_forwarded_proto}`, `${request_uri}` and `${host}`) and `code` (301, 302, 307 or 308, default 301).
  - **`return`**: a fixed response, with `code` (a 2XX, 4XX or 5XX, default 200), `type` (default `text/plain`), `body` (required, and it may use variables) and `headers`.
  - **`proxy`**: `pass` with changes, such as `rewritePath` and request or response headers.
- **`matches`**: each match has at least one condition, and exactly one `action` or `splits`.
  - **A condition** tests exactly one `header`, `cookie`, `argument` or `variable` against a `value`.
  - **A plain value** is compared ignoring case. `!` negates it, and `~` and `~*` make it a regular expression.
  - **Requests that no match takes** "will be handled by the default `action` or `splits`" of the route.
- **`splits`**: two or more `weight` and `action` pairs, with weights from 0 to 100 that add up to 100.

In nginx, these are things you have met in this course:

- **A route** is a `location` with the same path, written the same way.
- **A condition** is a `map` on `$http_NAME`, `$cookie_NAME`, `$arg_NAME` or the variable. A plain `map` string is compared ignoring case, just like a condition's value.
- **Splits** are what `split_clients` does ([[variables-and-maps]]).
- **`redirect` and `return`** are nginx's `return`. A `return` with a body takes its type from `default_type`.

The task below has you write that configuration.

Two more resources finish the picture:

- **VirtualServerRoute** lets a VirtualServer hand a path to a resource in another namespace, so that two teams share a host without sharing one object. The docs' example routes `/dynamic` to whatever VirtualServerRoutes carry the label `app: cafe`.
- **TransportServer** does for TCP and UDP what VirtualServer does for HTTP, through nginx's `stream` module, TLS passthrough included.

## Policy

A Policy is a reusable piece of behaviour that a VirtualServer, or one of its routes, refers to by name. A route's policies "override the policies of the same type defined in the `spec` of the VirtualServer". A rate limit, from the policy reference:

```yaml
apiVersion: k8s.nginx.org/v1
kind: Policy
metadata:
  name: rate-limit
spec:
  rateLimit:
    rate: 10r/s
    zoneSize: 10M
    key: ${binary_remote_addr}
```

This is the `limit_req_zone $binary_remote_addr zone=...:10m rate=10r/s;` and `limit_req` pair from [[rate-and-connection-limits]]. A VirtualServer uses it with `policies: [{name: rate-limit}]`, in its `spec` or on a route.

The types, and which need NGINX Plus:

| Policy | Needs NGINX Plus | With open-source nginx |
| --- | --- | --- |
| AccessControl, RateLimit, BasicAuth, APIKey | No (a RateLimit condition on a JWT claim does) | `allow` and `deny`, `limit_req`, `auth_basic`, a `map` on the key's header |
| IngressMTLS, EgressMTLS | No | `ssl_verify_client`, `proxy_ssl_*` ([[tls-in-nginx]]) |
| ExternalAuth | No | `auth_request` ([[access-control-and-auth]]) |
| CORS, HSTS | No | `add_header` |
| JWT (from a Secret or a JWKS URL) | Yes: "only available with NGINX Plus" | `auth_request` to a service that checks the token, or njs ([[njs-scripting]]) |
| OIDC | Built on NGINX Plus and njs | `auth_request` to an OpenID Connect proxy |
| OIDCNative | Yes, and the `enable-oidc` argument | The same |
| Cache | Only its purge option | `proxy_cache` |
| WAF | Yes: F5 WAF for NGINX is a Plus module | A WAF outside nginx, or a third-party module |

## From ingress-nginx to NIC

F5's migration guide maps ingress-nginx's annotations. It is the shortest move for a team that wants to keep its Ingress objects and stay on nginx:

| ingress-nginx | NIC on an Ingress | NIC VirtualServer |
| --- | --- | --- |
| `rewrite-target` | `nginx.org/rewrite-target` | `rewritePath` in a `proxy` action |
| `ssl-redirect` | `nginx.org/ssl-redirect` | |
| `force-ssl-redirect` | `nginx.org/redirect-to-https` | |
| `configuration-snippet`, `server-snippet` | `nginx.org/location-snippets`, `nginx.org/server-snippets` | `location-snippets`, `server-snippets` |
| `canary-by-header`, `canary-by-cookie`, `canary-weight` | | `matches` with header and cookie conditions, then `splits` |
| `enable-cors` | | `responseHeaders` with `add` |
| `limit-rps` | | A RateLimit Policy |

Three notes from the guide:

- **The redirect logic differs.** NIC "uses built-in `if` conditions" for the https redirect, where ingress-nginx used Lua.
- **Canary order matters.** ingress-nginx checked the header first, then the cookie, then the weight. A VirtualServer must list its matches in that order to behave the same.
- **Regex mode does not come along.** ingress-nginx turned all of a host's paths into case-insensitive regexes. A VirtualServer path is the location you write, so routes that only worked because of that mode break. The surprises listed in [the last lesson](gateway-fabric-and-migrating) need the same testing here.

NIC implements Ingress and its own resources. F5's Gateway API implementation is a separate product, NGINX Gateway Fabric, after [the next lesson](the-gateway-api) on the API itself.

```mistakes
- **Reading "NGINX Ingress Controller is retired".** The retired project is ingress-nginx. Check the repository and the annotation prefix before planning anything.
- **Copying `nginx.ingress.kubernetes.io/` annotations onto F5's controller.** It ignores them; its prefix is `nginx.org/`.
- **Expecting round robin.** NIC's default `lb-method` is `random two least_conn`.
- **Writing a VirtualServer path `/api` and expecting Ingress's element-wise Prefix.** It is an nginx prefix, so `/apix` matches too; write `/api/` and `=/api`, or a regex.
- **Expecting a condition's plain value to be case-sensitive.** It is compared ignoring case; use `~` for a case-sensitive regex.
- **Splits that do not add up to 100**, or a single split. The resource is refused.
- **Planning on JWT or OIDCNative policies with open-source nginx.** They need NGINX Plus; use `auth_request` or njs instead.
```

## Practice

```quiz
id: nic-which
question: "A manifest's annotations start with `nginx.org/`. Which controller is it written for?"
options:
  - "ingress-nginx, the retired community controller"
  - text: "F5's NGINX Ingress Controller"
    correct: true
  - "NGINX Gateway Fabric"
  - "Any nginx-based controller"
explain: "ingress-nginx uses `nginx.ingress.kubernetes.io/`. F5's controller uses `nginx.org/`, and `nginx.com/` for features that need NGINX Plus."
```

```quiz
id: nic-lb
question: "An Ingress for F5's controller sets no `nginx.org/lb-method`. How does nginx pick a pod?"
options:
  - "Round robin"
  - "By the client's IP hash"
  - text: "`random two least_conn`: two pods at random, then the one with fewer active connections"
    correct: true
  - "Through a Lua balancer"
explain: "That is the documented default; `\"round_robin\"` gives nginx's usual method."
```

```quiz
id: nic-path
question: "A VirtualServer has a route with `path: /tea`. Which requests does it match? Choose all that apply."
options:
  - text: "`/tea`"
    correct: true
  - text: "`/tea/green`"
    correct: true
  - text: "`/teapot`"
    correct: true
  - "`/TEA`"
explain: "A VirtualServer path is an nginx location path; a prefix is a plain string prefix, and it is case-sensitive."
```

```quiz
id: nic-plus
question: "Which of these Policy types need NGINX Plus? Choose all that apply."
options:
  - text: "JWT"
    correct: true
  - text: "OIDCNative"
    correct: true
  - "RateLimit with a key on the client address"
  - "BasicAuth"
  - "AccessControl"
explain: "JWT validation and native OIDC are Plus features. With open-source nginx, `auth_request` to a validating service, or njs, does the JWT job."
```

```quiz
id: nic-canary
question: "You move an ingress-nginx canary that uses a header, a cookie and a weight to a VirtualServer. What does F5's guide say about the order?"
options:
  - "The order does not matter; NIC checks the most specific condition first"
  - text: "List the header match first, then the cookie, then the weighted splits, because ingress-nginx checked them in that order"
    correct: true
  - "Weights are checked first, then the header and the cookie"
  - "Canaries cannot be moved; they need snippets"
explain: "Requests that no match takes fall to the route's default `action` or `splits`, so the weight goes there."
```

```task
id: nic-cafe
title: The cafe VirtualServer, by hand
goal: |
  `~/lab/k8s/cafe-virtualserver.yaml` is a VirtualServer for `shop.example.test`. Its comment says which lab back end plays each upstream's Service. Write the nginx configuration that does what it says, in `/etc/nginx/conf.d/cafe.conf`, and apply it with a reload:

  - Each route path is an nginx location path, written as in the resource.
  - The `/coffee` route's match compares the cookie as a VirtualServer does, ignoring case.
  - The `return` answers with the resource's type and body.
  - Paths that no route covers get 404.
setup: |
  mkdir -p /home/learner/lab/k8s
  nlab backends 3 > /dev/null
  tee /home/learner/lab/k8s/cafe-virtualserver.yaml > /dev/null <<'EOF'
  # Services: tea-svc is app1 (127.0.0.1:8081), coffee-svc is app2 (127.0.0.1:8082), coffee-dark-svc is app3 (127.0.0.1:8083)
  apiVersion: k8s.nginx.org/v1
  kind: VirtualServer
  metadata:
    name: cafe
    namespace: shop
  spec:
    host: shop.example.test
    upstreams:
      - name: tea
        service: tea-svc
        port: 80
      - name: coffee
        service: coffee-svc
        port: 80
      - name: coffee-dark
        service: coffee-dark-svc
        port: 80
    routes:
      - path: /tea
        action:
          pass: tea
      - path: /coffee
        matches:
          - conditions:
              - cookie: roast
                value: dark
            action:
              pass: coffee-dark
        action:
          pass: coffee
      - path: =/hours
        action:
          return:
            code: 200
            type: text/plain
            body: "open 7 to 19\n"
      - path: /cafe
        action:
          redirect:
            url: ${scheme}://${host}/coffee
            code: 301
  EOF
hints:
  - "One `upstream` per entry of `upstreams`, with its name. `proxy_pass http://$var;` picks a group by name when the variable's value is one."
  - "A `map $cookie_roast $coffee_upstream { ... }` with `dark` and a `default` chooses between `coffee-dark` and `coffee`. `map` compares plain strings ignoring case."
  - "In `location = /hours`, set `default_type text/plain;` and `return 200 \"open 7 to 19\\n\";`. The redirect is `return 301 $scheme://$host/coffee;`."
  - "Test the cookie with `curl -sS -m 10 -b roast=dark -o /dev/null -w '%header{x-app}\\n' http://shop.example.test/coffee`."
checks:
  - name: "/tea and /teapot go to tea (app1): a route path is an nginx prefix"
    run: for p in /tea /teapot; do curl -sS -m 5 -o /dev/null -w '%{http_code} %header{x-app} ' "http://shop.example.test$p" 2>&1; done
    expect: "200 app1 200 app1"
    within: 30
  - name: "/coffee goes to coffee (app2) with no cookie or roast=light, and to coffee-dark (app3) with roast=dark or roast=DARK"
    run: curl -sS -m 5 -o /dev/null -w '%header{x-app} ' http://shop.example.test/coffee 2>&1; for c in roast=light roast=dark roast=DARK; do curl -sS -m 5 -o /dev/null -w '%header{x-app} ' -b "$c" http://shop.example.test/coffee 2>&1; done
    expect: "app2 app2 app3 app3"
  - name: "/hours answers 200 text/plain with the body open 7 to 19"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %{content_type} ' http://shop.example.test/hours 2>&1; curl -sS -m 5 http://shop.example.test/hours 2>&1
    expect: "200 text/plain open 7 to 19"
  - name: "/hours is exact: /hours/x gets 404"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}' http://shop.example.test/hours/x 2>&1
    expect: "404"
  - name: "/cafe gets a 301 to /coffee"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' http://shop.example.test/cafe 2>&1
    expect: "301 http://shop.example.test/coffee"
  - name: "/ gets 404"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/cafe.conf > /dev/null <<'EOF'
  upstream tea         { server 127.0.0.1:8081; }
  upstream coffee      { server 127.0.0.1:8082; }
  upstream coffee-dark { server 127.0.0.1:8083; }

  map $cookie_roast $coffee_upstream {
      dark     coffee-dark;
      default  coffee;
  }

  server {
      listen 80;
      server_name shop.example.test;

      proxy_set_header Host $host;

      location /tea {
          proxy_pass http://tea;
      }

      location /coffee {
          proxy_pass http://$coffee_upstream;
      }

      location = /hours {
          default_type text/plain;
          return 200 "open 7 to 19\n";
      }

      location /cafe {
          return 301 $scheme://$host/coffee;
      }

      location / {
          return 404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
