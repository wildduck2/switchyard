---
id: gateway-fabric-and-migrating
title: "NGINX Gateway Fabric, ingress2gateway and the others"
summary: "Where an ingress-nginx user goes next. NGINX Gateway Fabric, F5's Gateway API implementation: a control plane that sends configuration over gRPC to an NGINX Agent beside each Gateway's own nginx, njs code that evaluates matches, and its own policies. How to read a conformance report before trusting an Extended feature. ingress2gateway 1.0, which converts Ingresses and over 30 ingress-nginx annotations and warns about the rest, and the five ingress-nginx behaviours to test before switching. Then how Envoy, Traefik, HAProxy, Caddy, Apache httpd and the clouds handle the same job."
minutes: 45
objectives:
  - "Describe NGINX Gateway Fabric's control plane, data plane and NGINX Agent, and how it evaluates matches that locations cannot"
  - "Read a Gateway API conformance report and say whether an implementation supports a feature"
  - "Say what ingress2gateway converts, what it warns about, and what you still have to check by hand"
  - "Convert an ingress-nginx canary and redirect to an HTTPRoute by hand"
  - "List the ingress-nginx behaviours a migration must test, and choose among the Gateway API implementations"
sources:
  - title: "GitHub: nginx/nginx-gateway-fabric"
    url: https://github.com/nginx/nginx-gateway-fabric
  - title: "GitHub: nginx/nginx-gateway-fabric releases"
    url: https://github.com/nginx/nginx-gateway-fabric/releases
  - title: "NGINX Gateway Fabric: Gateway architecture"
    url: https://docs.nginx.com/nginx-gateway-fabric/overview/gateway-architecture/
  - title: "NGINX Gateway Fabric: Custom policies"
    url: https://docs.nginx.com/nginx-gateway-fabric/overview/custom-policies/
  - title: "NGINX Gateway Fabric: Get started"
    url: https://docs.nginx.com/nginx-gateway-fabric/get-started/
  - title: "NGINX blog: How NGINX Gateway Fabric Implements Complex Routing Rules (2023)"
    url: https://blog.nginx.org/blog/how-nginx-gateway-fabric-implements-complex-routing-rules
  - title: "Gateway API conformance reports for v1.6"
    url: https://github.com/kubernetes-sigs/gateway-api/tree/main/conformance/reports/v1.6
  - title: "NGINX Gateway Fabric's v1.6 conformance report for 2.8.0"
    url: https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/conformance/reports/v1.6/nginx-nginx-gateway-fabric/experimental-2.8.0-default-report.yaml
  - title: "Kubernetes blog: Announcing Ingress2Gateway 1.0 (2026-03-20)"
    url: https://kubernetes.io/blog/2026/03/20/ingress2gateway-1-0-release/
  - title: "GitHub: kubernetes-sigs/ingress2gateway"
    url: https://github.com/kubernetes-sigs/ingress2gateway
  - title: "ingress2gateway: the ingress-nginx provider's annotations"
    url: https://raw.githubusercontent.com/kubernetes-sigs/ingress2gateway/main/pkg/i2gw/providers/ingressnginx/README.md
  - title: "Kubernetes blog: Before You Migrate, Five Surprising Ingress-NGINX Behaviors (2026-02-27)"
    url: https://kubernetes.io/blog/2026/02/27/ingress-nginx-before-you-migrate/
  - title: "Envoy Gateway documentation"
    url: https://gateway.envoyproxy.io/docs/
  - title: "GitHub: projectcontour/contour"
    url: https://github.com/projectcontour/contour
  - title: "GitHub: kgateway-dev/kgateway"
    url: https://github.com/kgateway-dev/kgateway
  - title: "Traefik: Kubernetes Gateway API provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/kubernetes/kubernetes-gateway/
  - title: "Traefik: Kubernetes CRD provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/kubernetes/kubernetes-crd/
  - title: "Traefik: Kubernetes Ingress NGINX provider"
    url: https://doc.traefik.io/traefik/reference/install-configuration/providers/kubernetes/kubernetes-ingress-nginx/
  - title: "HAProxy blog: Announcing HAProxy Unified Gateway 1.0 (2026-03-24)"
    url: https://www.haproxy.com/blog/announcing-haproxy-unified-gateway-1-0
  - title: "GitHub: haproxytech/kubernetes-ingress releases"
    url: https://github.com/haproxytech/kubernetes-ingress/releases
  - title: "GitHub: caddyserver/ingress"
    url: https://github.com/caddyserver/ingress
  - title: "Google Cloud: GKE Gateway API"
    url: https://docs.cloud.google.com/kubernetes-engine/docs/concepts/gateway-api
  - title: "AWS Load Balancer Controller: Gateway API"
    url: https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/gateway/gateway/
  - title: "Microsoft Learn: What is Application Gateway for Containers?"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/for-containers/overview
---

Most teams leaving ingress-nginx end up on a Gateway API implementation, as the Kubernetes project advises. This lesson covers four things:

- **The nginx-based implementation**: NGINX Gateway Fabric.
- **Checking an implementation's claims**: its conformance report.
- **The conversion tool**: ingress2gateway.
- **What a conversion cannot see**: the ingress-nginx behaviours you have to test.

It ends with the other implementations.

## NGINX Gateway Fabric

NGINX Gateway Fabric (NGF), from F5, "provides an implementation for the Gateway API using NGINX as the data plane". Its README lists the latest release, 2.8.1 (2026-11-03), with:

- **Gateway API** 1.6.3;
- **Kubernetes** 1.32 or later;
- **nginx** 1.31.7 open source, or NGINX Plus R37.2.

It supports Gateway, GatewayClass, HTTPRoute, GRPCRoute, TCPRoute, TLSRoute and UDPRoute. Version 2.8.0 (2026-10-14) added an AccessPolicy, cookie-based session persistence with open-source nginx, and active and passive health checks.

Its architecture, as the docs describe it, has two halves:

- **A control plane.** It "operates as a Deployment, serving as a Kubernetes controller". It watches Gateways, routes, Services, EndpointSlices and Secrets, and builds the configuration.
- **A data plane per Gateway.** "Each Gateway resource corresponds uniquely to a dedicated data plane deployment", a Deployment or a DaemonSet of pods that run nginx beside NGINX Agent. The configuration is "securely delivered to the data plane pods via a gRPC connection to the NGINX Agent". The Agent writes the files and "signals the NGINX Master process to reload the configuration".

With NGINX Plus, NGF changes upstream servers through the Plus API instead of reloading. With open-source nginx, a change of pods means new files and a reload ([[reloads-and-upgrades]]).

Compare ingress-nginx: one pod held the controller, which could read every Secret in the cluster, next to the nginx that faced the internet, and IngressNightmare went from one to the other. In NGF, the program with the API credentials does not run in the pod that takes the traffic, and one team's Gateway is not another team's process. NGF moved to this split in its 2.0 release, in 2025.

To try it, NGF's get-started guide uses kind:

1. **Create a cluster** with `kind create cluster --config cluster-config.yaml`. The config maps host ports 8080 and 8443 to the node ports the gateway will use.
2. **Install** the Gateway API CRDs with `kubectl kustomize`, then NGF with Helm:

   ```console
   $ helm install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric --create-namespace -n nginx-gateway
   ```

   The guide adds settings for the NodePorts.
3. **Route.** Apply a Gateway named `gateway` with `gatewayClassName: nginx`, and HTTPRoutes that send `cafe.example.com/coffee`, a PathPrefix, and `/tea`, an Exact match, to two apps.

### How it matches what locations cannot

[The previous lesson](the-gateway-api) wrote one header match as a `map`. A real route mixes paths, headers, query parameters and methods across many rules, in the Gateway API's precedence order. nginx `location` blocks match the path alone.

NGF's answer, which its team described in a 2023 blog post, uses njs ([[njs-scripting]]). Here is a sketch of what that post describes; later releases changed the details:

```nginx
server {
    server_name cafe.example.com;

    # one internal location per rule
    location /_rule1 { internal; proxy_pass http://v1-app$request_uri; }
    location /_rule2 { internal; proxy_pass http://v2-app$request_uri; }

    # the one public location for the path
    location / {
        set $http_matches '[ ... ]';     # the matches, as JSON, in precedence order
        js_content httpmatches.redirect;
    }
}
```

- **`location /_rule1 { internal; ... }`**: one location per rule. `internal` means no client can request it directly; only an internal redirect reaches it.
- **`proxy_pass http://v1-app$request_uri;`**: the original URI goes to the back end, since the internal redirect changed `$uri`.
- **`set $http_matches '...'`**: the path's matches as JSON, each with the internal location it leads to, sorted by the Gateway API's precedence.
- **`js_content httpmatches.redirect;`**: an njs function that reads the list, accepts "the first match that the request satisfies", and calls `r.internalRedirect()` to that rule's location. With no match, the answer is 404; on an error, 500.

Weights, as in the previous lesson, come from `split_clients`.

### NGF's own policies

Everything the Gateway API does not cover, NGF adds as policy resources that attach to Gateway API objects:

| Policy | Does | Attachment | Targets |
| --- | --- | --- | --- |
| AccessPolicy | Allows or denies client IP addresses | Inherited | Gateway, HTTPRoute, GRPCRoute |
| ClientSettingsPolicy | Settings for client connections (body size, keepalive) | Inherited | Gateway, HTTPRoute, GRPCRoute |
| ProxySettingsPolicy | Settings for connections to back ends | Inherited | Gateway, HTTPRoute, GRPCRoute |
| RateLimitPolicy | Local rate limits | Inherited | Gateway, HTTPRoute, GRPCRoute |
| ObservabilityPolicy | Tracing, metrics or logging | Direct | HTTPRoute, GRPCRoute |
| UpstreamSettingsPolicy | Load balancing and connections per Service | Direct | Service |
| SnippetsPolicy | Raw nginx configuration | Direct | Gateway |
| WAFPolicy | F5 WAF for NGINX, "a separate add-on to NGINX Plus" | Inherited | Gateway, HTTPRoute, GRPCRoute |
| PayloadProcessor | Checks LLM traffic with F5 AI Guardrails | Inherited | Gateway, HTTPRoute |

- **Inherited** means a policy on a Gateway applies to the routes below it, unless a route sets its own.
- **Direct** means it applies only to what it names.

Snippets are back, but a SnippetsPolicy attaches only to a Gateway, the cluster operator's object, so route authors do not get them. WAFPolicy needs NGINX Plus. With open-source nginx, the WAF has to run outside nginx.

These policies are NGF's own. Envoy Gateway's BackendTrafficPolicy or Traefik's Middleware do similar jobs with different fields. A route that uses them is no longer portable.

## Conformance reports

Every implementation claims Gateway API support. The conformance reports show what it means. Each implementation runs the project's conformance tests and submits the result to the `kubernetes-sigs/gateway-api` repository, under `conformance/reports/<API version>/<implementation>/`. The v1.6 folder holds reports from, among others, NGINX Gateway Fabric, Envoy Gateway, Istio, kgateway, Cilium, Traefik, Kong, the GKE Gateway controller and the AWS Load Balancer Controller. NGF's report for 2.8.0, shortened:

```yaml
apiVersion: gateway.networking.k8s.io/v1
gatewayAPIChannel: experimental
gatewayAPIVersion: v1.6.3
implementation:
  organization: nginx
  project: nginx-gateway-fabric
  version: v2.8.0
kind: ConformanceReport
mode: default
profiles:
- core:
    result: success
    statistics:
      Failed: 0
      Passed: 36
      Skipped: 0
  extended:
    result: success
    statistics:
      Failed: 0
      Passed: 51
      Skipped: 0
    supportedFeatures:
    - BackendTLSPolicy
    - GatewayAddressEmpty
    - GatewayBackendClientCertificate
    ...
  name: GATEWAY-HTTP
  summary: Core tests succeeded. Extended tests succeeded.
```

- **`gatewayAPIVersion` and `gatewayAPIChannel`**: the API release and channel tested against.
- **`implementation.version`**: the implementation's version that was tested, 2.8.0 here.
- **`profiles`**: groups of tests by kind of gateway. `GATEWAY-HTTP` covers HTTPRoute. NGF's report also has `GATEWAY-GRPC`, `GATEWAY-TLS`, `GATEWAY-TCP` and `GATEWAY-UDP`, all with `result: success`.
- **`core`**: the Core tests, which every implementation must pass. 36 passed, none failed or were skipped.
- **`extended.supportedFeatures`**: the Extended features the implementation claims, each tested. The list goes on past these three lines.

Before a route relies on an Extended feature, such as a URLRewrite, a RequestMirror or a 307 redirect, find that feature in the reports of every implementation you might run it on.

## ingress2gateway

ingress2gateway is SIG Network's conversion tool. Version 1.0 came out on 2026-03-20. "Before the 1.0 release, Ingress2Gateway only supported three Ingress-NGINX annotations. For the 1.0 release, Ingress2Gateway supports over 30 common annotations". Its providers read Ingress and controller-specific resources: apisix, cilium, ingress-nginx, istio, gce, kong, nginx (F5's controller), openapi and traefik.

You install it with `go install github.com/kubernetes-sigs/ingress2gateway@v1.0.0` or `brew install ingress2gateway`, then run it:

```console
$ ingress2gateway print --input-file my-manifest.yaml --providers=ingress-nginx > gwapi.yaml
```

- **`print`**: writes the Gateway API resources "in a YAML, JSON, or KYAML format to stdout". It changes nothing in a cluster.
- **`--input-file`**: reads the Ingresses from files, separated by commas. Without it, the tool reads them from the cluster: `--namespace NAME` for one namespace, `--all-namespaces` (`-A`) for all of them.
- **`--providers=ingress-nginx`**: which controller's annotations to understand.
- **`--emitter agentgateway|envoy-gateway|kgateway`**: also emits that implementation's own extension resources for what the standard API cannot say.
- **`-o yaml|json|kyaml`**: the output format.

What the ingress-nginx provider converts, from its README:

| Annotation | Becomes |
| --- | --- |
| `canary`, `canary-by-header`, `canary-by-header-value` | A rule with an `HTTPHeaderMatch` that sends to the canary back end |
| `canary-weight`, `canary-weight-total` | Weighted `backendRefs` (total 100 by default) |
| `rewrite-target` | A URLRewrite with `ReplaceFullPath`; captures such as `$1` are flagged |
| `app-root` | A RequestRedirect, 302, with `ReplaceFullPath`, on a rule that matches `/` exactly |
| `permanent-redirect`, `temporal-redirect` | A RequestRedirect, 301 or 302 unless `...-redirect-code` says otherwise |
| `ssl-redirect: "false"` | Turns off the 308 redirect to https that TLS Ingresses otherwise get |
| `upstream-vhost` | A RequestHeaderModifier that sets `Host` |
| `use-regex` | `RegularExpression` path matches |
| `enable-cors` and the `cors-*` settings | A CORS filter |
| The proxy timeouts | Gateway API timeouts, best effort |
| `backend-protocol: GRPC` or `HTTPS` | A GRPCRoute, or a BackendTLSPolicy |
| `ssl-passthrough` | A TLSRoute in Passthrough mode |

The README lists what it does not convert:

- **With a warning**: `canary-by-header-pattern`, `canary-by-cookie`, `proxy-redirect-from` and `proxy-redirect-to`, and `custom-headers`.
- **With no equivalent at all**: `proxy-ssl-verify-depth` and `proxy-ssl-protocols`.
- **The snippets**: like every annotation not on the list, they are unsupported. The tool says so: "Unsupported annotation nginx.ingress.kubernetes.io/configuration-snippet".

The warnings are the point of the tool. Its 1.0 announcement: "Ingress2Gateway is a migration assistant, not a one-shot replacement". Its own example prints an INFO note on a converted regex path: "Using case-insensitive regex path matches. You may want to change this."

A small example. This Ingress has TLS, so ingress-nginx redirected plain HTTP with a 308, and `rewrite-target: /` without captures, which since 0.22.0 sends every path under `/api` to the back end as `/`:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: api
  namespace: shop
  annotations:
    nginx.ingress.kubernetes.io/rewrite-target: /
spec:
  ingressClassName: nginx
  tls:
  - hosts:
    - api.example.test
    secretName: api-tls
  rules:
  - host: api.example.test
    http:
      paths:
      - path: /api
        pathType: Prefix
        backend:
          service:
            name: api
            port:
              number: 80
```

In substance, the conversion is a Gateway with listeners on 80 and 443, plus two HTTPRoutes:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: api-ssl-redirect
  namespace: shop
spec:
  parentRefs:
  - name: nginx
    sectionName: api-example-test-http
  hostnames:
  - api.example.test
  rules:
  - filters:
    - type: RequestRedirect
      requestRedirect:
        scheme: https
        statusCode: 308
```

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: api
  namespace: shop
spec:
  parentRefs:
  - name: nginx
    sectionName: api-example-test-https
  hostnames:
  - api.example.test
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /api
    filters:
    - type: URLRewrite
      urlRewrite:
        path:
          type: ReplaceFullPath
          replaceFullPath: /
    backendRefs:
    - name: api
      port: 80
```

- **`name: nginx`** in `parentRefs`: the Gateway in the tool's own example is called `nginx`, like the IngressClass. The route and listener names here are illustrative; read the tool's output for the real ones.
- **The first route** attaches only to the HTTP listener, and its one rule has no matches, so it matches every path and answers with a 308 to https. That rule is what ingress-nginx did for a TLS Ingress without being asked.
- **`ReplaceFullPath: /`** is a faithful copy of `rewrite-target: /`, every path to `/`. If the authors meant "strip `/api`", the right filter is `ReplacePrefixMatch: /`. The tool cannot know which one they meant; you can.

## Five behaviours to test before you switch

The Kubernetes blog's "Before You Migrate" post lists five ingress-nginx behaviours that a converted route does not keep. Each one has a test:

1. **Regex matches are prefixes and ignore case.** `/[A-Z]{3}` matched `/uuid`, because it was `~* "^/[A-Z]{3}"`. "Most Envoy-based Gateway API implementations do a full case-sensitive match". Write `(?i)/[a-z]{3}.*` to keep the old behaviour, or decide it was a bug.
2. **`use-regex` changed every path of the host, across Ingresses.** Paths in other teams' Ingresses that worked by accident, such as an Exact `/Header` that caught `/headers`, stop working.
3. **`rewrite-target` implied regex.** The same as 2, even where nobody wrote `use-regex`.
4. **A missing trailing slash got a 301.** An Exact or Prefix `/my-path/` made `/my-path` answer 301 to `/my-path/`, the nginx behaviour from [the first lesson](traffic-into-a-cluster). "Conformant Gateway API implementations do not add redirects silently". Clients that relied on it get 404, unless you add a RequestRedirect rule for the bare path.
5. **URLs were normalised before matching.** `/ip/abc/../../uuid` and `////uuid` both reached an Exact `/uuid`. Istio, Envoy Gateway and kgateway normalise `.` and `..` segments by default; other implementations may not. If your back ends relied on it, test it.

A migration that keeps working is done in stages:

1. **Inventory** the Ingresses, annotations, snippets and regex hosts.
2. **Convert** with ingress2gateway, and read every warning.
3. **Install** the new implementation beside ingress-nginx, on its own address.
4. **Test** the new address before any DNS change, with `curl -m 10 --resolve shop.example.test:443:192.0.2.10 https://shop.example.test/...`. Try paths with and without a slash, in another case, with `..`, and every regex.
5. **Move** traffic gradually, and remove ingress-nginx last.

## How others do it

Every major proxy has a Kubernetes front door, and almost all of them now implement the Gateway API:

| Product | Kubernetes front door | Gateway API |
| --- | --- | --- |
| nginx | NGINX Gateway Fabric; F5's NGINX Ingress Controller for Ingress and VirtualServer; ingress-nginx, retired 2026-03-24 | NGF 2.8.1 (1.6.3), with a v1.6 conformance report |
| Envoy | Envoy Gateway, Istio, Contour, kgateway | All of them; Envoy Gateway is the Envoy project's own |
| Traefik | Traefik Proxy with its IngressRoute CRDs, Ingress, and an ingress-nginx annotation provider | Standard v1.6.3: HTTPRoute, GRPCRoute, TLSRoute; TCPRoute from Experimental |
| HAProxy | HAProxy Kubernetes Ingress Controller; HAProxy Unified Gateway | Unified Gateway 1.0 (1.3 to 1.5); the Ingress controller removed its support in v3.4.0 |
| Caddy | No first-party controller; `caddyserver/ingress` is work in progress | No |
| Apache httpd | None in use | No |
| Cloud | GKE Gateway controller, AWS Load Balancer Controller, Azure Application Gateway for Containers | Yes, programming the provider's own load balancers |

- **Envoy.**
  - **Envoy Gateway** is "an open source project for managing Envoy Proxy as a standalone or Kubernetes-based application gateway". Its docs are at v1.10, released on 2026-11-06. Its own policy resources (EnvoyProxy, BackendTrafficPolicy, ClientTrafficPolicy, SecurityPolicy) do the jobs of NGF's policies.
  - **Istio** is a service mesh whose gateways speak the Gateway API.
  - **Contour** deploys "the Envoy proxy as a reverse proxy" and has its own HTTPProxy resource.
  - **kgateway**, a CNCF sandbox project that started as Gloo in 2018, is another Envoy control plane.

  Envoy takes its configuration over xDS with no reload at all, which suits a controller that changes it all day ([[envoy-compared]]).
- **Traefik.**
  - **Gateway API**: its provider "supports Standard version v1.6.3 of the Gateway API specification".
  - **Its own CRDs**: IngressRoute, Middleware, TraefikService, IngressRouteTCP and IngressRouteUDP.
  - **The `kubernetesIngressNGINX` provider** reads Ingresses written for ingress-nginx and translates "many of the ingress-nginx annotations" into Traefik's routers and middlewares. It keeps the Ingress objects and the annotations, which makes it the closest thing to a drop-in replacement ([[traefik-compared]]).
- **HAProxy.**
  - **The Ingress controller**: HAProxy Technologies' Kubernetes Ingress Controller is for Ingress only. Its v3.4.0 (2026-11-12) removed Gateway API support and config snippets.
  - **HAProxy Unified Gateway 1.0** (2026-03-24), "free, open-source", is the Gateway API product. It supports Gateway API 1.3 to 1.5 with HTTPRoute and TLSRoute passthrough, and Ingress support is promised for "later in 2026" ([[haproxy-compared]]).
- **Caddy.** The caddyserver organisation's controller describes itself as a "WIP Caddy 2 ingress controller for Kubernetes", with no releases. Caddy runs in clusters as an app server, behind another controller ([[caddy-compared]]).
- **Apache httpd.** No Kubernetes controller for it is in use. Like Caddy, it runs as an app behind the cluster's front door ([[apache-httpd-compared]]).
- **The clouds.** They implement the Gateway API by programming their own load balancers. There is no proxy in your cluster to tune, and only the features their load balancers have ([[cdns-and-cloud-load-balancers]]).
  - **The GKE Gateway controller** is "Google's implementation of the Gateway API for Cloud Load Balancing". It is Google-hosted, outside the cluster, with GatewayClasses such as `gke-l7-global-external-managed`, `gke-l7-regional-external-managed` and `gke-l7-rilb`.
  - **The AWS Load Balancer Controller** maps HTTPRoute and GRPCRoute to an ALB (since v2.14.0), and TCP, UDP and TLS routes to an NLB (since v2.13.3). It is built for Gateway API v1.6.0, and cannot mix layer-4 and layer-7 routes on one Gateway.
  - **Azure's Application Gateway for Containers** is a managed layer-7 service whose data plane Azure runs "outside the cluster". The ALB Controller in the cluster translates Ingress and Gateway API resources into its configuration.

Every vendor publishes performance comparisons that favour its own product. Treat them as vendor sources, and measure with your own routes.

### When you would pick each

- **NGINX Gateway Fabric**: you know nginx, want the Gateway API, and may want NGINX Plus or F5 support later.
- **F5's NGINX Ingress Controller**: you want to keep Ingress objects on nginx and can rewrite the annotations to `nginx.org/` or VirtualServers.
- **Traefik with its ingress-nginx provider**: you need to leave ingress-nginx soon with the fewest changes to your manifests, and test what the provider does not translate.
- **Envoy Gateway, Istio or kgateway**: you want the most-used Gateway API data plane, configuration without reloads, or you already run Istio's mesh.
- **HAProxy Unified Gateway**: you run HAProxy elsewhere and want the same proxy at the edge of the cluster.
- **A cloud's controller**: you want no proxy to operate at all, and the provider's load balancer does everything your routes need.

```mistakes
- **Applying ingress2gateway's output without reading its warnings.** The warnings list exactly what did not convert.
- **Keeping regex paths as converted.** They were case-insensitive prefixes under ingress-nginx; under most implementations they are full, case-sensitive matches.
- **Forgetting the redirects ingress-nginx added by itself:** the 308 to https for TLS Ingresses, and the 301 for a missing slash.
- **Assuming the new gateway normalises `..` and repeated slashes.** Some do by default, some do not; test it.
- **Treating one implementation's policy resources as portable.** NGF's RateLimitPolicy and Envoy Gateway's BackendTrafficPolicy are not the same API.
- **Choosing HAProxy's Ingress controller for the Gateway API.** Since v3.4.0 that is HAProxy Unified Gateway's job.
- **Trusting "supports Gateway API" without the conformance report.** Check the version tested and the Extended features listed.
```

## Practice

```quiz
id: ngf-plane
question: "In NGINX Gateway Fabric 2.x, how does a change to an HTTPRoute reach nginx?"
options:
  - "The controller, in the same container as nginx, rewrites nginx.conf and reloads it"
  - text: "The control plane sends the configuration over gRPC to NGINX Agent in the Gateway's own data-plane pods, and the Agent writes it and reloads nginx"
    correct: true
  - "A Lua balancer inside nginx receives it over HTTP"
  - "nginx polls the Kubernetes API"
explain: "Each Gateway has its own data plane; with NGINX Plus, back-end changes go through the Plus API without a reload."
```

```quiz
id: ngf-njs
question: "Why did NGINX Gateway Fabric use njs to evaluate HTTPRoute matches?"
options:
  - "Because nginx cannot proxy to Kubernetes Services without it"
  - text: "Because `location` blocks match on the path alone, and a route's matches mix headers, query parameters and methods in a precedence order"
    correct: true
  - "Because njs is faster than `location` matching"
  - "Because the Gateway API requires JavaScript"
explain: "One public location runs njs, which picks the first match in precedence order and redirects internally to that rule's location."
```

```quiz
id: mig-report
question: "You want to use a RequestMirror filter and may run on two implementations. Where do you check that both support it?"
options:
  - "In the Gateway API spec: every filter is Core"
  - text: "In each implementation's conformance report, under the HTTP profile's Extended `supportedFeatures`"
    correct: true
  - "In ingress2gateway's provider README"
  - "In the GatewayClass's status"
explain: "RequestMirror is Extended: optional, but tested and listed when an implementation claims it."
```

```quiz
id: mig-i2g
question: "Which statements about ingress2gateway 1.0 are true? Choose all that apply."
options:
  - text: "`print` writes Gateway API resources to stdout and changes nothing in the cluster"
    correct: true
  - text: "It converts over 30 common ingress-nginx annotations and warns about the ones it does not"
    correct: true
  - "It converts `configuration-snippet` into an `ExtensionRef` filter"
  - "Its output can be applied without review, since every conversion is tested"
explain: "Its own announcement calls it \"a migration assistant, not a one-shot replacement\"; snippets are reported as unsupported."
```

```quiz
id: mig-slash
question: "Under ingress-nginx, a Prefix path `/docs/` made `/docs` answer 301 to `/docs/`. After moving to a conformant Gateway API implementation with PathPrefix `/docs/`, what does `/docs` get?"
options:
  - "The same 301"
  - text: "No redirect: unless another rule matches it, a 404, so add a RequestRedirect rule if clients need the old behaviour"
    correct: true
  - "The content of `/docs/`"
  - "A 308"
explain: "The 301 was nginx's special processing for a prefix location ending in a slash; Gateway API implementations do not add redirects silently."
```

```quiz
id: mig-cloud
question: "Which Gateway API implementation runs outside your cluster, hosted by the provider, and only programs load balancers?"
options:
  - "Envoy Gateway"
  - "NGINX Gateway Fabric"
  - text: "The GKE Gateway controller"
    correct: true
  - "Traefik"
explain: "Google's docs: both GKE Gateway controllers are Google-hosted and watch the cluster's API; the load balancers carry the traffic."
```

```task
id: mig-shop-route
title: Convert the shop's canary and redirect
goal: |
  `~/lab/k8s/shop-ingresses.yaml` holds three ingress-nginx Ingresses in namespace `shop`: the shop, its canary and a legacy redirect. `~/lab/k8s/lab-gateway.yaml` is the Gateway that replaces the controller. Write the HTTPRoute, or HTTPRoutes, that a careful conversion gives, in `~/lab/k8s/shop-route.yaml`. There is no cluster or ingress2gateway here; a checker parses your file.

  - Every HTTPRoute is `gateway.networking.k8s.io/v1`, in namespace `shop`, attached to `lab-gateway`, for the host `shop.example.test`.
  - A request with `X-Canary: always` goes only to the canary's Service, as `canary-by-header` with `canary-by-header-value` did.
  - Every other request is split by the canary weight: 10 in 100 to the canary, the rest to the shop.
  - `/legacy` and everything under it get the permanent redirect to the URL in the annotation.

  Use the Services and ports the Ingresses name.
setup: |
  mkdir -p /home/learner/lab/k8s
  f=/home/learner/lab/k8s/shop-ingresses.yaml
  tee $f > /dev/null <<'EOF'
  apiVersion: networking.k8s.io/v1
  kind: Ingress
  metadata:
    name: shop
    namespace: shop
  spec:
    ingressClassName: nginx
    rules:
      - host: shop.example.test
        http:
          paths:
            - path: /
              pathType: Prefix
              backend:
                service:
                  name: shop-v1
                  port:
                    number: 80
  EOF
  echo '---' >> $f
  tee -a $f > /dev/null <<'EOF'
  apiVersion: networking.k8s.io/v1
  kind: Ingress
  metadata:
    name: shop-canary
    namespace: shop
    annotations:
      nginx.ingress.kubernetes.io/canary: "true"
      nginx.ingress.kubernetes.io/canary-by-header: X-Canary
      nginx.ingress.kubernetes.io/canary-by-header-value: always
      nginx.ingress.kubernetes.io/canary-weight: "10"
  spec:
    ingressClassName: nginx
    rules:
      - host: shop.example.test
        http:
          paths:
            - path: /
              pathType: Prefix
              backend:
                service:
                  name: shop-v2
                  port:
                    number: 80
  EOF
  echo '---' >> $f
  tee -a $f > /dev/null <<'EOF'
  apiVersion: networking.k8s.io/v1
  kind: Ingress
  metadata:
    name: shop-legacy
    namespace: shop
    annotations:
      nginx.ingress.kubernetes.io/permanent-redirect: https://shop.example.test/catalog
  spec:
    ingressClassName: nginx
    rules:
      - host: shop.example.test
        http:
          paths:
            - path: /legacy
              pathType: Prefix
              backend:
                service:
                  name: shop-v1
                  port:
                    number: 80
  EOF
  tee /home/learner/lab/k8s/lab-gateway.yaml > /dev/null <<'EOF'
  apiVersion: gateway.networking.k8s.io/v1
  kind: Gateway
  metadata:
    name: lab-gateway
    namespace: shop
  spec:
    gatewayClassName: nginx
    listeners:
      - name: http
        protocol: HTTP
        port: 80
        hostname: shop.example.test
  EOF
hints:
  - "Two rules match PathPrefix `/`: one with `headers: [{name: X-Canary, value: always}]` and one without. The header rule wins by precedence, wherever you list it."
  - "The weighted rule has two `backendRefs`, `shop-v1` with `weight: 90` and `shop-v2` with `weight: 10` (any 9 to 1 ratio works)."
  - "The redirect is a `RequestRedirect` filter with `statusCode: 301`, `scheme: https`, `hostname: shop.example.test` and `path: {type: ReplaceFullPath, replaceFullPath: /catalog}`, on a PathPrefix `/legacy` rule with no backendRefs."
  - "Write the file with `tee /home/learner/lab/k8s/shop-route.yaml > /dev/null <<'EOF'`, indenting with spaces."
checks:
  - name: "Each HTTPRoute is gateway.networking.k8s.io/v1 in namespace shop, attached to lab-gateway, for shop.example.test"
    run: |
      python3 - /home/learner/lab/k8s/shop-route.yaml <<'PY'
      @include shared/kyaml.py
      for r in httproutes(sys.argv[1]):
          m = d(r.get("metadata"))
          s = d(r.get("spec"))
          name = m.get("name")
          if r.get("apiVersion") != "gateway.networking.k8s.io/v1":
              fail("HTTPRoute %s has apiVersion %r, not gateway.networking.k8s.io/v1" % (name, r.get("apiVersion")))
          if m.get("namespace") != "shop":
              fail("HTTPRoute %s is in namespace %r, not shop" % (name, m.get("namespace")))
          refs = [d(p) for p in lst(s.get("parentRefs"))]
          if not any(p.get("name") == "lab-gateway" and p.get("namespace") in (None, "shop") for p in refs):
              fail("HTTPRoute %s has parentRefs %r, none of them lab-gateway" % (name, refs))
          if lst(s.get("hostnames")) != ["shop.example.test"]:
              fail("HTTPRoute %s has hostnames %r, not [shop.example.test]" % (name, s.get("hostnames")))
      print("ok")
      PY
    expect: ok
  - name: "A rule for PathPrefix / with the header X-Canary: always sends only to shop-v2, port 80"
    run: |
      python3 - /home/learner/lab/k8s/shop-route.yaml <<'PY'
      @include shared/kyaml.py
      seen = False
      for rule in rules(sys.argv[1]):
          for pt, pv, hs, qs in matches(rule):
              if pt == "PathPrefix" and pv == "/" and hs == [("x-canary", "Exact", "always")] and not qs:
                  seen = True
                  be = backends(rule)
                  if list(be) != [("shop-v2", 80)]:
                      fail("the X-Canary rule sends to %r, not only shop-v2 port 80" % sorted(be))
      if not seen:
          fail("no rule matches PathPrefix / with the header X-Canary: always (Exact)")
      print("ok")
      PY
    expect: ok
  - name: "The rule for PathPrefix / without a header sends nine requests to shop-v1 for each one to shop-v2"
    run: |
      python3 - /home/learner/lab/k8s/shop-route.yaml <<'PY'
      @include shared/kyaml.py
      found = None
      for rule in rules(sys.argv[1]):
          for pt, pv, hs, qs in matches(rule):
              if pt == "PathPrefix" and pv == "/" and not hs and not qs:
                  found = backends(rule)
      if found is None:
          fail("no rule matches PathPrefix / without a header match")
      a = found.get(("shop-v1", 80), 0)
      b = found.get(("shop-v2", 80), 0)
      if set(found) != set([("shop-v1", 80), ("shop-v2", 80)]) or b == 0 or a != 9 * b:
          fail("the rule for / sends %r; shop-v1 port 80 should get nine times the weight of shop-v2 port 80" % sorted(found.items()))
      print("ok")
      PY
    expect: ok
  - name: "PathPrefix /legacy answers a 301 to https://shop.example.test/catalog, with no backendRefs"
    run: |
      python3 - /home/learner/lab/k8s/shop-route.yaml <<'PY'
      @include shared/kyaml.py
      hit = None
      for rule in rules(sys.argv[1]):
          for pt, pv, hs, qs in matches(rule):
              if pt == "PathPrefix" and pv == "/legacy":
                  hit = rule
      if hit is None:
          fail("no rule matches PathPrefix /legacy")
      rr = filters(hit, "RequestRedirect")
      if len(rr) != 1:
          fail("the /legacy rule has %d RequestRedirect filters, not 1" % len(rr))
      r = d(rr[0].get("requestRedirect"))
      p = d(r.get("path"))
      got = (r.get("statusCode"), r.get("scheme"), r.get("hostname", "shop.example.test"), r.get("port", 443), p.get("type"), p.get("replaceFullPath"))
      if got != (301, "https", "shop.example.test", 443, "ReplaceFullPath", "/catalog"):
          fail("the redirect has statusCode, scheme, hostname, port, path type, path = %r" % (got,))
      if lst(hit.get("backendRefs")):
          fail("the /legacy rule also has backendRefs; a redirect answers by itself")
      print("ok")
      PY
    expect: ok
solution: |
  tee /home/learner/lab/k8s/shop-route.yaml > /dev/null <<'EOF'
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
              value: /
            headers:
              - name: X-Canary
                value: always
        backendRefs:
          - name: shop-v2
            port: 80
      - matches:
          - path:
              type: PathPrefix
              value: /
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
              value: /legacy
        filters:
          - type: RequestRedirect
            requestRedirect:
              scheme: https
              hostname: shop.example.test
              statusCode: 301
              path:
                type: ReplaceFullPath
                replaceFullPath: /catalog
  EOF
```
