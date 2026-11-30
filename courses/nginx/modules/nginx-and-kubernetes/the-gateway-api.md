---
id: the-gateway-api
title: "The Gateway API"
summary: "The successor to Ingress, and what every controller is moving to: GatewayClass, Gateway and the route kinds, split by the roles that own them, with their GA dates from v1.0 in October 2023 to v1.7 in October 2026 and the Standard and Experimental channels. A Gateway and an HTTPRoute field by field: listeners and allowedRoutes, path, header and query matches, the precedence rules, weights, and the filters with their Core and Extended support. Then the same route in nginx: map for the header, split_clients for the weights, return and rewrite for the redirect, and proxy_pass with a URI for the prefix rewrite."
minutes: 45
objectives:
  - "Name the Gateway API's resources and the role that owns each, and say which are GA since which release"
  - "Read a Gateway's listeners and allowedRoutes, and an HTTPRoute's parentRefs, hostnames, matches, filters and backendRefs"
  - "Apply the Gateway API's precedence rules to say which rule takes a request"
  - "Say which filters are Core and which Extended, and why that matters for portability"
  - "Write the nginx configuration for an HTTPRoute with a header match, weights, a redirect and a prefix rewrite"
sources:
  - title: "Kubernetes: Gateway API"
    url: https://kubernetes.io/docs/concepts/services-networking/gateway/
  - title: "Kubernetes: Ingress"
    url: https://kubernetes.io/docs/concepts/services-networking/ingress/
  - title: "Kubernetes blog: Gateway API v1.0, GA Release (2023-10-31)"
    url: https://kubernetes.io/blog/2023/10/31/gateway-api-ga/
  - title: "Kubernetes blog: Gateway API v1.5 (2026-04-21)"
    url: https://kubernetes.io/blog/2026/04/21/gateway-api-v1-5/
  - title: "GitHub: kubernetes-sigs/gateway-api releases"
    url: https://github.com/kubernetes-sigs/gateway-api/releases
  - title: "Gateway API source: httproute_types.go"
    url: https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/apis/v1/httproute_types.go
  - title: "Gateway API source: shared_types.go"
    url: https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/apis/v1/shared_types.go
  - title: "Google Open Source blog: The end of an era, transitioning away from ingress-nginx (2026-02-12)"
    url: https://opensource.googleblog.com/2026/02/the-end-of-an-era-transitioning-away-from-ingress-nginx.html
  - title: "nginx: the split_clients module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: the map module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: the rewrite directive"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite
resources:
  - title: "Gateway API documentation"
    url: https://gateway-api.sigs.k8s.io/
    kind: docs
    note: "The project's own site: concepts, the API reference, guides and the list of implementations."
---

The previous two lessons showed the same features written three ways:

- **ingress-nginx**: `nginx.ingress.kubernetes.io/rewrite-target`.
- **F5's controller**: `nginx.org/rewrite-target`, or `rewritePath` in a VirtualServer.
- **Elsewhere**: a third spelling for Traefik, a fourth for HAProxy.

None of it moves between controllers, and that was by design: the Ingress spec has hosts, paths, back ends and TLS, and nothing else. The Kubernetes project's answer is the Gateway API. Its docs call it "the successor to the Ingress API", and the Ingress page says "The Kubernetes project recommends using Gateway instead of Ingress."

## What Ingress could not say

- **One object, two owners.** Certificates, ports and the load balancer belong to whoever runs the cluster. Paths and back ends belong to the teams that run the apps. An Ingress holds both, so either the app teams can change TLS, or every route change goes through the operators.
- **Everything else is an annotation.** Header matches, weights, redirects, rewrites and timeouts are strings that only one controller understands.
- **HTTP only.** "An Ingress does not expose arbitrary ports or protocols", and "only supports a single TLS port, 443". TCP, UDP and gRPC need controller-specific resources.
- **No references across namespaces.** A route cannot point to a Service in another namespace, even when both teams want it to.

The Kubernetes docs list the Gateway API's design principles:

- **Role-oriented**: "kinds are modeled after organizational roles that are responsible for managing Kubernetes service networking".
- **Portable**: the API is custom resources "supported by many implementations".
- **Expressive**: it supports "header-based matching, traffic weighting, and others that were only possible in Ingress by using custom annotations".
- **Extensible**: "Gateway allows for custom resources to be linked at various layers of the API".

## Resources and roles

The docs name three roles:

- **The infrastructure provider** "manages infrastructure that allows multiple isolated clusters to serve multiple tenants, e.g. a cloud provider".
- **The cluster operator** "manages clusters and is typically concerned with policies, network access, application permissions, etc."
- **The application developer** "manages an application running in a cluster and is typically concerned with application-level configuration and Service composition".

Each resource belongs to one of them:

| Resource | Owner | What it says | Standard (GA) since |
| --- | --- | --- | --- |
| GatewayClass | Infrastructure provider | A kind of gateway, and the controller that implements it | v1.0 (2023-10-31) |
| Gateway | Cluster operator | One gateway: its listeners (port, protocol, host name, TLS) and which routes may attach | v1.0 |
| HTTPRoute | Application developer | HTTP routing: matches, filters, back ends | v1.0 |
| GRPCRoute | Application developer | gRPC routing by service and method | v1.1 (2024-05-09) |
| BackendTLSPolicy | Application developer | TLS from the gateway to a back end | v1.4 (2025-10-06) |
| TLSRoute | Application developer | TLS routing by SNI, passed through or terminated | v1.5 (2026-04-21) |
| ListenerSet | Cluster operator or application developer | Listeners defined apart from a Gateway and merged onto it, "more than 64 listeners" on one Gateway | v1.5 |
| ReferenceGrant | The owner of the namespace referred to | Permission for objects in another namespace to refer to this one's Services or Secrets | v1 in v1.5 |
| TCPRoute, UDPRoute | Application developer | Layer-4 routing | v1.6 (2026-06-29) |

Some facts about how the API ships:

- **CRDs, not built in.** The API is custom resource definitions, installed on their own. "Unlike other Kubernetes APIs, you don't need to upgrade to the latest version of Kubernetes to get the latest version of Gateway API": v1.5 needs Kubernetes 1.30 or later.
- **Two channels.** The **Standard** channel holds what is stable. The **Experimental** channel adds fields and resources that may still change. Google's blog notes that the Standard channel has had no breaking change "for over two years".
- **A release train since v1.5.** On a feature-freeze date, "any features that are ready are shipped in the release".
- **The current releases.** v1.6.3, the latest patch of 1.6, came out on 2026-10-06. v1.7.0 followed on 2026-10-29 and brought HTTPRoute retries to Standard.
- **Status on every object.** An implementation reports back. An HTTPRoute's `status.parents` holds conditions per Gateway, such as `Accepted` and `ResolvedRefs`. When a route does nothing, read them first.

## A Gateway

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: shop-gateway
  namespace: infra
spec:
  gatewayClassName: nginx
  listeners:
  - name: http
    protocol: HTTP
    port: 80
    hostname: "*.example.test"
    allowedRoutes:
      namespaces:
        from: All
  - name: https
    protocol: HTTPS
    port: 443
    hostname: "*.example.test"
    tls:
      mode: Terminate
      certificateRefs:
      - kind: Secret
        name: example-test-tls
    allowedRoutes:
      namespaces:
        from: Selector
        selector:
          matchLabels:
            shop-gateway-access: "true"
```

- **`gatewayClassName: nginx`**: the GatewayClass, and so the controller, that builds this gateway. A GatewayClass is a small object whose `spec.controllerName` names the controller, such as `example.com/gateway-controller` in the Kubernetes docs.
- **`listeners`**: what the gateway accepts, each with a `name`, a `protocol` (`HTTP`, `HTTPS`, `TLS`, `TCP` or `UDP`), a `port` and an optional `hostname`.
- **`tls.mode: Terminate`**: the gateway decrypts with the certificates in `certificateRefs`. `Passthrough` sends the TLS stream on unopened, for a TLSRoute.
- **`allowedRoutes.namespaces.from`**: which namespaces may attach routes to this listener.
  - **`Same`**, the default: only the Gateway's own namespace.
  - **`All`**: every namespace.
  - **`Selector`**: namespaces whose labels match.

  This is how an operator shares one gateway with several teams, and keeps the others out.

## An HTTPRoute

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: site
  namespace: web
spec:
  parentRefs:
  - name: shop-gateway
    namespace: infra
    sectionName: http
  hostnames:
  - www.example.test
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /app
      headers:
      - name: X-Version
        value: v2
    backendRefs:
    - name: web-v2
      port: 80
  - matches:
    - path:
        type: PathPrefix
        value: /app
    backendRefs:
    - name: web-v1
      port: 80
      weight: 3
    - name: web-v2
      port: 80
      weight: 1
  - matches:
    - path:
        type: PathPrefix
        value: /legacy
    filters:
    - type: RequestRedirect
      requestRedirect:
        statusCode: 301
        path:
          type: ReplacePrefixMatch
          replacePrefixMatch: /app
  - matches:
    - path:
        type: PathPrefix
        value: /static
    filters:
    - type: URLRewrite
      urlRewrite:
        path:
          type: ReplacePrefixMatch
          replacePrefixMatch: /
    backendRefs:
    - name: assets
      port: 80
```

- **`parentRefs`**: the Gateway this route attaches to, by `name` and `namespace`. `sectionName` picks one listener by its name; without it, the route attaches to every listener that allows it.
- **`hostnames`**: the host names this route serves, within what the listener allows.
- **`rules`**: each rule has `matches`, optional `filters` and `backendRefs`.
- **`matches`**: a request matches a rule when it matches any of the rule's matches, and it matches a match when every condition in it holds.
  - **`path`**: `type` and `value`. If a rule has no matches, "the default is a prefix path match on "/", which has the effect of matching every HTTP request".
  - **`headers`**: `name` and `value`. Header names match in any case: "Name matching MUST be case-insensitive". The `type` is `Exact` (the default, Core) or `RegularExpression` (implementation-specific).
  - **`queryParams`** and **`method`**: the same idea for the query string and the HTTP method.
- **`backendRefs`**: Services by `name` and `port`, with an optional `weight`. "If unspecified, weight defaults to 1", and "If weight is set to 0, no traffic should be forwarded for this entry". Here, web-v1 gets three requests in four.
- **`filters`**: changes made on the way, below.

The path types:

| type | Matches |
| --- | --- |
| `Exact` | "the URL path exactly and with case sensitivity" |
| `PathPrefix` | A prefix "split by `/`", "case-sensitive and done on a path element by element basis": `/abc` matches `/abc`, `/abc/` and `/abc/def`, but not `/abcd` |
| `RegularExpression` | Implementation-specific: "implementations can support POSIX, PCRE, RE2 or any other regular expression dialect" |

### Precedence

When several rules match, the spec, in `httproute_types.go`, decides. Across all the rules of all the routes on a gateway, precedence goes to the match with:

1. an "Exact" path match;
2. a "Prefix" path match "with largest number of characters";
3. a method match;
4. the "largest number of header matches";
5. the "largest number of query param matches".

Ties between routes are broken by the oldest route first, then by namespace and name. Ties within one route go to "the FIRST matching rule (in list order)".

In the route above, a request for `/app/x` with `X-Version: v2` matches both `/app` rules. They tie on the path, and the first has one header match to the second's none, so the first wins wherever it is listed.

### Filters

| Filter | Support | What it does | In nginx |
| --- | --- | --- | --- |
| `RequestHeaderModifier` | Core | Sets, adds or removes request headers | `proxy_set_header`; an empty value removes |
| `RequestRedirect` | Core (status 301 and 302; 303, 307 and 308 are Extended; default 302) | Answers with a redirect, changing scheme, host, port or path | `return` or `rewrite ... permanent` |
| `ResponseHeaderModifier` | Extended | Changes response headers | `add_header`, `proxy_hide_header` |
| `URLRewrite` | Extended | Changes the host or path before proxying | `proxy_set_header Host`, `proxy_pass` with a URI, `rewrite ... break` |
| `RequestMirror` | Extended | Copies requests to another back end | `mirror` |
| `CORS` | Extended, Standard since v1.5 | Answers CORS preflights and adds the headers | `add_header` and a `return 204` for `OPTIONS` ([[headers-and-cors]]) |
| `ExtensionRef` | Implementation-specific | Calls the implementation's own resource | Whatever that resource does |

The support levels are what makes the API portable:

- **Core**: every conformant implementation supports it.
- **Extended**: optional, but an implementation that claims it must pass the same tests, and says so in its conformance report ([the next lesson](gateway-fabric-and-migrating)).
- **Implementation-specific**: anything goes.

A route that keeps to Core and to the Extended features both implementations claim moves between them unchanged.

`ReplacePrefixMatch` replaces the matched prefix and keeps the rest. The spec's own examples:

| Request | Prefix match | Replacement | Result |
| --- | --- | --- | --- |
| `/foo/bar` | `/foo` | `/xyz` | `/xyz/bar` |
| `/foo/bar` | `/foo/` | `/xyz` | `/xyz/bar` |
| `/foo` | `/foo` | `/xyz` | `/xyz` |
| `/foo/bar` | `/foo` | (empty) | `/bar` |
| `/foo/` | `/foo` | `/` | `/` |

It "is only compatible with a `PathPrefix` HTTPRouteMatch". `ReplaceFullPath` replaces the whole path instead.

## The route in nginx

Every part of the `site` route has an nginx counterpart you have used in this course:

| Route | nginx |
| --- | --- |
| A PathPrefix match | `location = /app` and `location /app/` |
| A header match that beats a rule without one | `map $http_x_version ...`, defaulting to the other rule's choice |
| Weights | `split_clients` on `$request_id`, which is random per request ([[variables-and-maps]]) |
| A back end chosen at run time | `proxy_pass http://$var;`, where the value names an `upstream` group, so no resolver is needed |
| `RequestRedirect` with `ReplacePrefixMatch` | `rewrite ^/legacy(/.*)$ /app$1 permanent;`, and `return 301` for the bare prefix ([[rewrites-and-redirects]]) |
| `URLRewrite` with `ReplacePrefixMatch: /` | `proxy_pass http://assets/;`: a URI in `proxy_pass` replaces the part that matched the location ([[reverse-proxy-basics]]) |
| No rule matches | `return 404` |

web-v1, web-v2 and assets are app1, app2 and app3:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
# HTTPRoute web/site, by hand
upstream web-v1 { server 127.0.0.1:8081; }
upstream web-v2 { server 127.0.0.1:8082; }
upstream assets { server 127.0.0.1:8083; }

# rule 2: weights 3 and 1, drawn per request
split_clients "${request_id}" $site_weighted {
    75%  web-v1;
    *    web-v2;
}

# rule 1 beats rule 2 when its header matches
map $http_x_version $site_app {
    ~^v2$    web-v2;
    default  $site_weighted;
}

server {
    listen 80;
    server_name www.example.test;

    proxy_set_header Host $host;

    # rules 1 and 2: PathPrefix /app
    location = /app { proxy_pass http://$site_app; }
    location /app/  { proxy_pass http://$site_app; }

    # rule 3: RequestRedirect 301, ReplacePrefixMatch /app
    location = /legacy { return 301 /app$is_args$args; }
    location /legacy/  { rewrite ^/legacy(/.*)$ /app$1 permanent; }

    # rule 4: URLRewrite, ReplacePrefixMatch /
    location = /static { proxy_pass http://assets/; }
    location /static/  { proxy_pass http://assets/; }

    # no rule matches
    location / { return 404; }
}
EOF
```

- **`split_clients "${request_id}" $site_weighted`**: hashes the key with MurmurHash2 and gives the first 75% of the hash range to `web-v1`, and the rest (`*`) to `web-v2`. `$request_id` is 16 random bytes in hex, new for every request, so each request is drawn on its own, as Gateway API weights are. A key such as the client address would instead pin each client to one side, which is A/B testing, not weighting.
- **`map $http_x_version $site_app`**: the header rule. `~^v2$` is a case-sensitive regular expression, because `map` compares plain strings ignoring case, and an Exact match compares the value as written. Every other request takes `$site_weighted`, so the map's `default` is another variable.
- **`proxy_pass http://$site_app;`**: the value is `web-v1` or `web-v2`, and nginx looks a variable's value up among the `upstream` groups before it tries DNS. With no URI after the name, the request's own URI goes to the back end.
- **`return 301 /app$is_args$args;`**: for the bare `/legacy`. `$is_args` is `?` when there is a query string, so the query is kept. nginx makes the relative path a full URL with the request's host.
- **`rewrite ^/legacy(/.*)$ /app$1 permanent;`**: everything below `/legacy`, with the rest of the path in `$1`. `permanent` makes it a 301, and `rewrite` keeps the query string by itself.
- **`proxy_pass http://assets/;`**: the `/` after the group name is a URI. It replaces the part of the path that matched the location: `/static/` in one location, `/static` in the other.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/legacy | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-Version: v2' "http://www.example.test/app/[1-5]" | jq -r .app | sort | uniq -c
      5 app2
$ curl -sS -m 10 "http://www.example.test/app/[1-100]" | jq -r .app | sort | uniq -c
     74 app1
     26 app2
$ curl -sS -m 10 -H 'X-Version: V2' "http://www.example.test/app/[1-100]" | jq -r .app | sort | uniq -c
     77 app1
     23 app2
```
<!-- capture: with X-Version: v2 all five answers are app2; without it, and with V2, roughly three in four are app1 and the counts vary -->

- **`-H 'X-Version: v2'`**: all five requests take the header rule.
- **No header**: about three in four go to app1. The exact counts differ on every run, since each request is drawn at random.
- **`X-Version: V2`**: not the exact value, so these requests are weighted too.

```console runnable
$ for p in /legacy '/legacy/item?id=7'; do curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' "http://www.example.test$p"; done
301 http://www.example.test/app
301 http://www.example.test/app/item?id=7
$ for p in /static /static/css/site.css; do curl -sS -m 10 "http://www.example.test$p" | jq -r '.app + " " + .path'; done
app3 /
app3 /css/site.css
$ for p in /appendix /; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://www.example.test$p"; done
404
404
```
<!-- capture: the two 301s keep the rest of the path and the query; /static arrives as / and /static/css/site.css as /css/site.css; /appendix and / are 404 -->

- **The redirects** replace `/legacy` with `/app` and keep the rest, the query string included.
- **The rewrites** reach app3 with `/static` taken off, as in the spec's last example row.
- **`/appendix`** is not below the element `/app`, so no rule matches it.

This works because the route is small. A route with a dozen rules mixing paths, headers, query parameters and methods does not fit `location` blocks, which match on the path alone. NGINX Gateway Fabric's answer, in the next lesson, runs njs code to evaluate matches in precedence order.

Clean up before the task:

```console runnable
$ sudo rm /etc/nginx/conf.d/site.conf; sudo nginx -s reload
```

```mistakes
- **A route in a namespace the listener does not allow.** `allowedRoutes` defaults to `Same`; the route's status says it was not accepted.
- **A `backendRef` to a Service in another namespace with no ReferenceGrant there.** The reference does not resolve (`ResolvedRefs` is false).
- **Relying on rule order for precedence.** Exact beats prefix, longer prefixes beat shorter ones, and more header matches beat fewer, wherever the rules are listed. Order only breaks ties.
- **Assuming `RegularExpression` is portable.** Its dialect and even its anchoring are up to the implementation.
- **Using an Extended filter and calling the route portable.** Check that each implementation's conformance report lists it.
- **`ReplacePrefixMatch` on an Exact path match.** It is only valid with `PathPrefix`; use `ReplaceFullPath`.
- **In nginx, a `map` with a plain string for an Exact header value.** `map` ignores case; use a `~^value$` regex.
- **`split_clients` keyed on the client address for weights.** Each client then always lands on one side; key on `$request_id`.
```

## Practice

```quiz
id: gw-owner
question: "In the Gateway API's role model, who owns the Gateway object, with its listeners, ports and certificates?"
options:
  - "The infrastructure provider"
  - text: "The cluster operator"
    correct: true
  - "The application developer"
  - "Whoever creates the first HTTPRoute"
explain: "The provider owns the GatewayClass, the operator the Gateway, and application developers their routes."
```

```quiz
id: gw-precedence
question: "An HTTPRoute lists rule A, PathPrefix `/shop`, first, then rule B, PathPrefix `/shop` with a header match `X-Canary: always`. A request for `/shop/cart` has `X-Canary: always`. Which rule takes it?"
options:
  - "Rule A, because it is listed first"
  - text: "Rule B, because it has more header matches"
    correct: true
  - "Either one, at random"
  - "Neither; the route is refused for overlapping rules"
explain: "Header matches come before list order in the precedence rules. List order only breaks ties."
```

```quiz
id: gw-prefix
question: "Which request paths does a `PathPrefix` match on `/abc` match? Choose all that apply."
options:
  - text: "`/abc`"
    correct: true
  - text: "`/abc/`"
    correct: true
  - text: "`/abc/def`"
    correct: true
  - "`/abcd`"
  - "`/ABC/def`"
explain: "PathPrefix is element by element and case-sensitive, the spec's own example."
```

```quiz
id: gw-replace
question: "A rule matches PathPrefix `/foo` and has a URLRewrite with `ReplacePrefixMatch: /xyz`. What path does the back end get for `/foo/bar?x=1`?"
options:
  - text: "`/xyz/bar?x=1`"
    correct: true
  - "`/xyz?x=1`"
  - "`/xyz/foo/bar?x=1`"
  - "`/foo/bar?x=1`, since URLRewrite only changes the host"
explain: "The matched prefix is replaced and the rest of the path kept: the first row of the spec's table."
```

```quiz
id: gw-core
question: "Which HTTPRoute filters are Core, so every conformant implementation supports them? Choose all that apply."
options:
  - text: "`RequestHeaderModifier`"
    correct: true
  - text: "`RequestRedirect` with status 301 or 302"
    correct: true
  - "`URLRewrite`"
  - "`RequestMirror`"
  - "`ResponseHeaderModifier`"
explain: "URLRewrite, RequestMirror, ResponseHeaderModifier and CORS are Extended; check the conformance report before relying on them."
```

```quiz
id: gw-weight
question: "A rule's backendRefs are `a` with no weight, and `b` with `weight: 0`. Where do requests go?"
options:
  - "Half to each"
  - text: "All to `a`: an unset weight is 1, and weight 0 gets no traffic"
    correct: true
  - "All to `b`"
  - "Nowhere; a weight of 0 makes the rule invalid"
explain: "From the spec: \"If unspecified, weight defaults to 1\" and \"If weight is set to 0, no traffic should be forwarded for this entry.\""
```

```task
id: gw-shop-route
title: The shop's HTTPRoute, by hand
goal: |
  `~/lab/k8s/shop-httproute.yaml` is an HTTPRoute for `shop.example.test`. Its comment says which lab back end plays each Service. Write the nginx configuration that routes as the HTTPRoute does, in `/etc/nginx/conf.d/shop.conf`, and apply it with a reload:

  - Under `/shop`, a request with `X-Canary: always` goes to `shop-canary`. Every other request is drawn at random by the weights, separately for each request.
  - `/old-shop` and everything below it get the redirect, with the rest of the path kept.
  - `/api` and everything below it reach `shop-api` with the prefix replaced by `/`.
  - A request that no rule matches gets 404.
setup: |
  mkdir -p /home/learner/lab/k8s
  nlab backends 3 > /dev/null
  tee /home/learner/lab/k8s/shop-httproute.yaml > /dev/null <<'EOF'
  # Services: shop-v1 is app1 (127.0.0.1:8081), shop-v2 is app2 (127.0.0.1:8082),
  # shop-canary is app3 (127.0.0.1:8083), shop-api is app1 (127.0.0.1:8081)
  apiVersion: gateway.networking.k8s.io/v1
  kind: HTTPRoute
  metadata:
    name: shop
    namespace: shop
  spec:
    parentRefs:
      - name: lab-gateway
    hostnames:
      - shop.example.test
    rules:
      - matches:
          - path:
              type: PathPrefix
              value: /shop
        backendRefs:
          - name: shop-v1
            port: 80
            weight: 90
          - name: shop-v2
            port: 80
            weight: 10
      - matches:
          - path:
              type: PathPrefix
              value: /shop
            headers:
              - name: X-Canary
                value: always
        backendRefs:
          - name: shop-canary
            port: 80
      - matches:
          - path:
              type: PathPrefix
              value: /old-shop
        filters:
          - type: RequestRedirect
            requestRedirect:
              statusCode: 301
              path:
                type: ReplacePrefixMatch
                replacePrefixMatch: /shop
      - matches:
          - path:
              type: PathPrefix
              value: /api
        filters:
          - type: URLRewrite
            urlRewrite:
              path:
                type: ReplacePrefixMatch
                replacePrefixMatch: /
        backendRefs:
          - name: shop-api
            port: 80
  EOF
hints:
  - "The header rule is listed second, but it has more header matches, so it wins. A `map $http_x_canary` whose `default` is the `split_clients` variable does that."
  - "`split_clients \"${request_id}\" $shop_weighted { 90% shop-v1; * shop-v2; }` draws each request on its own."
  - "Each PathPrefix is two locations, `= /p` and `/p/`. The redirect is `return 301` for the bare prefix and `rewrite ... permanent` below it; the rewrite is `proxy_pass http://shop-api/;`."
  - "Count the split with `curl -sS -m 10 \"http://shop.example.test/shop/[1-100]\" | jq -r .app | sort | uniq -c`."
checks:
  - name: "Without the header, /shop splits between app1 and app2, most to app1, none to app3"
    run: |
      curl -sS -m 10 "http://shop.example.test/shop/[1-200]" 2>&1 | grep -o '"app": "app[0-9]*"' | cut -d'"' -f4 | sort | uniq -c | awk '{n[$2]=$1} END {if (n["app1"] + n["app2"] == 200 && n["app2"] > 0 && n["app2"] < 60 && n["app3"] == 0) print "split ok"; else printf "of 200 requests: app1=%d app2=%d app3=%d\n", n["app1"], n["app2"], n["app3"]}'
    expect: "split ok"
    within: 30
  - name: "With X-Canary: always, every /shop request goes to app3"
    run: |
      curl -sS -m 10 -H 'X-Canary: always' "http://shop.example.test/shop/[1-20]" 2>&1 | grep -o '"app": "app[0-9]*"' | cut -d'"' -f4 | sort | uniq -c | awk '{printf "%s=%s ", $2, $1}'
    expect: "app3=20"
  - name: "/old-shop and /old-shop/item get a 301 to /shop and /shop/item"
    run: for p in /old-shop /old-shop/item; do curl -sS -m 5 -o /dev/null -w '%{http_code} %{redirect_url} ' "http://shop.example.test$p" 2>&1; done
    expect: "301 http://shop.example.test/shop 301 http://shop.example.test/shop/item"
  - name: "/api reaches app1 as / and /api/items as /items"
    run: for p in /api /api/items; do curl -sS -m 5 "http://shop.example.test$p" 2>&1 | jq -j '.app + " " + .path + " "' 2>&1; done
    expect: "app1 / app1 /items"
  - name: "/shopping, /apix and / get 404"
    run: for p in /shopping /apix /; do curl -sS -m 5 -o /dev/null -w '%{http_code} ' "http://shop.example.test$p" 2>&1; done
    expect: "404 404 404"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop-v1     { server 127.0.0.1:8081; }
  upstream shop-v2     { server 127.0.0.1:8082; }
  upstream shop-canary { server 127.0.0.1:8083; }
  upstream shop-api    { server 127.0.0.1:8081; }

  split_clients "${request_id}" $shop_weighted {
      90%  shop-v1;
      *    shop-v2;
  }

  map $http_x_canary $shop_pool {
      ~^always$  shop-canary;
      default    $shop_weighted;
  }

  server {
      listen 80;
      server_name shop.example.test;

      proxy_set_header Host $host;

      location = /shop { proxy_pass http://$shop_pool; }
      location /shop/  { proxy_pass http://$shop_pool; }

      location = /old-shop { return 301 /shop$is_args$args; }
      location /old-shop/  { rewrite ^/old-shop(/.*)$ /shop$1 permanent; }

      location = /api { proxy_pass http://shop-api/; }
      location /api/  { proxy_pass http://shop-api/; }

      location / { return 404; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
