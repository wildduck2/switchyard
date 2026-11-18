---
id: traffic-into-a-cluster
title: "How traffic reaches a pod"
summary: "The path a request takes into a Kubernetes cluster: pods, Services of type ClusterIP, NodePort, LoadBalancer and ExternalName, and why HTTP needs one more layer. Then the Ingress resource field by field, the IngressClass and the controller that has to act on it, and how paths, hosts, TLS and the default back end match. Finally the nginx configuration that says the same thing: server blocks, exact and prefix locations, and the 301 that nginx adds for a missing slash. There is no cluster in this lab: the resources are YAML, and you write the configuration a controller would."
minutes: 35
objectives:
  - "Say what each type of Service gives, and why routing by host and path needs an Ingress or a Gateway"
  - "Read an Ingress field by field, and say what an ingress controller does with it"
  - "Match requests against Exact, Prefix and ImplementationSpecific paths, wildcard hosts and the default back end"
  - "Write the nginx configuration that routes like an Ingress, including element-wise prefixes and a one-label wildcard"
  - "Name the controllers built on nginx, Envoy, HAProxy and Traefik, and the cloud ones"
sources:
  - title: "Kubernetes: Service"
    url: https://kubernetes.io/docs/concepts/services-networking/service/
  - title: "Kubernetes: Ingress"
    url: https://kubernetes.io/docs/concepts/services-networking/ingress/
  - title: "Kubernetes: Gateway API"
    url: https://kubernetes.io/docs/concepts/services-networking/gateway/
  - title: "ingress-nginx: How it works"
    url: https://kubernetes.github.io/ingress-nginx/how-it-works/
  - title: "nginx: the location directive"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: Server names"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "NGINX Gateway Fabric: Get started (on kind)"
    url: https://docs.nginx.com/nginx-gateway-fabric/get-started/
resources:
  - title: "Caddy ingress controller (community, work in progress)"
    url: https://github.com/caddyserver/ingress
    kind: tool
    note: "The only Caddy controller in the caddyserver organisation, marked WIP."
---

[[nginx-in-containers]] ran nginx in a container that you started and configured yourself. In Kubernetes, nobody starts the proxy by hand and almost nobody writes its configuration. A program called a controller reads objects from the Kubernetes API and writes `nginx.conf` from them. This module is about those programs:

- **ingress-nginx**, the Kubernetes project's own controller, which by one estimate ran in about half of cloud native environments, and was retired in March 2026.
- **F5's NGINX Ingress Controller**, a different project with a confusingly similar name.
- **The Gateway API**, the successor to Ingress.
- **NGINX Gateway Fabric**, which implements the Gateway API with nginx.
- **ingress2gateway**, which converts Ingress resources to the Gateway API.
- **The other Gateway API implementations.**

This lesson lays the ground: the path a request takes into a cluster, what an Ingress says, and the nginx configuration that says the same thing.

```note No cluster in this lab
The lab has no Kubernetes: no `kubectl`, kind, k3s or minikube, and the node could not run a cluster beside nginx. Here is how the module works instead:

- **The lessons** show the resources as YAML and explain every field.
- **Most tasks** have you write, on the node's nginx, the configuration a controller would generate from those resources, and test it with curl against labapp.
- **One task** writes a Gateway API manifest, which a small Python checker reads.

To try the real thing, run a cluster on your own machine with kind (Kubernetes in Docker) or minikube. NGINX Gateway Fabric's [get-started guide](https://docs.nginx.com/nginx-gateway-fabric/get-started/) does it on kind, with a Gateway, two HTTPRoutes and curl.
```

## Pods and Services

A **pod** is one or more containers that share a network namespace, so they share one IP address. Pods are replaced, not repaired: a Deployment that scales up, rolls out a new image or loses a node makes new pods with new addresses. Nothing outside should hold a pod's address.

A **Service** gives a set of pods a stable name and address:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: web
  namespace: shop
spec:
  type: ClusterIP
  selector:
    app: web
  ports:
    - name: http
      port: 80
      targetPort: 8080
```

- **`apiVersion: v1` and `kind: Service`**: every Kubernetes object names its API group and version and its kind. Services are in the core group, which is written as the bare version `v1`.
- **`metadata.name` and `namespace`**: the object's name, unique for its kind within a namespace. A namespace is a folder for names and permissions; a team usually owns one.
- **`selector`**: the labels a pod must carry to be one of this Service's back ends. Kubernetes keeps EndpointSlice objects that list the addresses of the matching pods that are ready.
- **`ports`**: `port` is the port the Service answers on; `targetPort` is the container's port that traffic goes to.
- **`type`**: how far the Service reaches. There are four types.

| Type | What it gives |
| --- | --- |
| `ClusterIP` | "Exposes the Service on a cluster-internal IP", reachable only inside the cluster, plus a DNS name such as `web.shop.svc.cluster.local`. The default |
| `NodePort` | "Exposes the Service on each Node's IP at a static port", taken from a range that is 30000-32767 by default (`--service-node-port-range`), as well as the cluster IP |
| `LoadBalancer` | Asks the cloud provider for an external load balancer in front of the node ports. "Kubernetes does not directly offer a load balancing component": on bare metal, something like MetalLB has to provide one |
| `ExternalName` | A DNS CNAME to a name outside the cluster; no proxying at all |

A Service balances connections, not requests. On each node, kube-proxy (or a replacement such as Cilium) turns connections to the cluster IP into connections to one of the ready pods. It works at layer 4: it never sees a host name, a path or a header.

## Why HTTP needs one more layer

Picture a shop with a web front end, an API and a status page, all on one public name with TLS. With Services alone:

- **One `LoadBalancer` per Service**: each one is a cloud load balancer with its own public address and bill.
- **No routing by host or path**: `shop.example.test/api` and `shop.example.test/` cannot go to different Services from one address.
- **TLS in every app**: each app holds its own certificate, and each one does its own redirects from http.

What the shop needs is one front door that terminates TLS for many names and routes by host and path to many Services. That is a reverse proxy, the subject of this course. Kubernetes describes such a front door with two APIs:

- **The Ingress API** (`networking.k8s.io/v1`). Its page now says "The Kubernetes project recommends using Gateway instead of Ingress. The Ingress API has been frozen."
- **The Gateway API**, GA since October 2023, which [the fourth lesson](the-gateway-api) covers.

## The Ingress resource

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: site
  namespace: shop
spec:
  ingressClassName: nginx
  tls:
    - hosts:
        - www.example.test
      secretName: www-tls
  defaultBackend:
    service:
      name: web
      port:
        number: 80
  rules:
    - host: www.example.test
      http:
        paths:
          - path: /docs
            pathType: Prefix
            backend:
              service:
                name: docs
                port:
                  number: 80
          - path: /
            pathType: Prefix
            backend:
              service:
                name: web
                port:
                  number: 80
```

- **`ingressClassName: nginx`**: which controller should act on this Ingress. It names an IngressClass object, and that object's `spec.controller` names the controller; ingress-nginx's is `k8s.io/ingress-nginx`. The docs are blunt: "You must have an Ingress controller to satisfy an Ingress. Only creating an Ingress resource has no effect."
- **`tls`**: the host names to serve over TLS, and the Secret that holds their certificate. That Secret has type `kubernetes.io/tls`, with the keys `tls.crt` and `tls.key`. The Ingress API "only supports a single TLS port, 443", and different names share it through SNI.
- **`defaultBackend`**: where a request goes when no rule matches. Without one, the controller has its own; ingress-nginx's answers 404.
- **`rules[].host`**: matched against the request's host name. A rule without a host matches every host. A wildcard such as `*.example.test` matches exactly one label: `a.example.test` but not `a.b.example.test`, nor `example.test` itself.
- **`http.paths[]`**: a `path`, a `pathType` and the `backend` that gets the request.
- **`backend.service`**: a Service in the Ingress's own namespace, by `name`, and its port by `number` (or by `name`, the port's name in the Service).

The `pathType` decides what a path matches:

| pathType | Matches |
| --- | --- |
| `Exact` | The URL path exactly, case-sensitively |
| `Prefix` | A prefix split by `/`, element by element, case-sensitively, with a trailing slash ignored. `/aaa/bbb` matches `/aaa/bbb`, `/aaa/bbb/` and `/aaa/bbb/ccc`, but not `/aaa/bbbxyz`. `/` matches everything |
| `ImplementationSpecific` | Whatever the IngressClass's controller decides. For ingress-nginx, a regular expression when regex mode is on, as the next lesson shows |

When several paths match, "the longest matching path" wins, and when an Exact and a Prefix path are the same length, Exact wins.

## What a controller does

A controller is a loop:

1. **Watch** Ingress, Service, EndpointSlice and Secret objects through the API.
2. **Build a model** of what the proxy should do. ingress-nginx's docs: "on every change, we have to rebuild a new model from scratch".
3. **Render** the proxy's configuration from the model. For ingress-nginx, "the final representation of the NGINX configuration is generated from a Go template".
4. **Apply it.** nginx-based controllers reload nginx, or change what they can without a reload. Envoy-based ones push it over Envoy's API.

Most controllers put one of two proxies behind that loop:

- **nginx**, because it was already the reverse proxy most people ran, and because its configuration is text that a template can write and a reload applies without dropping connections. ingress-nginx, F5's NGINX Ingress Controller and NGINX Gateway Fabric are the nginx ones; Kong's controllers drive Kong Gateway, which is built on OpenResty, nginx with Lua.
- **Envoy**, because it was built to be configured through an API (xDS), so a control plane can push changes with no reload at all. Contour, Envoy Gateway, Istio and kgateway are Envoy-based.

The rest:

- **HAProxy**: the HAProxy Kubernetes Ingress Controller and, since March 2026, HAProxy Unified Gateway.
- **Traefik**: its own resources as well as Ingress and the Gateway API.
- **Apache httpd and Caddy**: no first-party controller. A Caddy one in the caddyserver organisation calls itself work in progress.
- **The clouds**: the AWS Load Balancer Controller, the GKE Gateway controller and Azure's Application Gateway for Containers do not run a proxy in the cluster at all. They program the provider's own load balancers.

The last lesson compares them.

## An Ingress as nginx configuration

Everything in an Ingress has a direct nginx counterpart. These are the translations this module uses:

| Ingress | nginx |
| --- | --- |
| `host: www.example.test` | A `server` block with `server_name www.example.test;` |
| `host: "*.example.test"` | `server_name ~^[^.]+\.example\.test$;`. nginx's own `*.example.test` "matches not only www.example.org but www.sub.example.org as well", one label too many |
| `pathType: Exact`, `path: /status` | `location = /status` |
| `pathType: Prefix`, `path: /docs` | Two locations, `location = /docs` and `location /docs/`, since `location /docs` would also match `/docsearch` |
| `pathType: Prefix`, `path: /` | `location /` |
| A Service and its port | An `upstream` with the Service's address, or with its pods' addresses taken from the EndpointSlices |
| `defaultBackend` | A `location /` in each host's server for paths no rule matches, and a `default_server` for hosts no rule matches |
| `tls` | `listen 443 ssl;`, with `ssl_certificate` and `ssl_certificate_key` from the Secret |

The precedence is nearly free. nginx checks `=` locations first, then picks the longest matching prefix. That is the Ingress order, longest path first with Exact winning a tie, as long as no regular-expression location gets in the way: regex locations are checked after the prefixes and win over them. The next lesson shows what that did to ingress-nginx.

Here is the `site` Ingress above, without its TLS and default back end. The Service `web` is played by app1 on port 8081 and `docs` by app2 on 8082:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
# Ingress shop/site, by hand
upstream web  { server 127.0.0.1:8081; }   # Service web, port 80
upstream docs { server 127.0.0.1:8082; }   # Service docs, port 80

server {
    listen 80;
    server_name www.example.test;           # rules[0].host

    proxy_set_header Host $host;

    # path /docs, pathType Prefix: the element itself, and everything under it
    location = /docs { proxy_pass http://docs; }
    location /docs/  { proxy_pass http://docs; }

    # path /, pathType Prefix
    location / { proxy_pass http://web; }
}
EOF
```

- **`upstream web { server 127.0.0.1:8081; }`**: one group per Service. A controller that balances over the pods itself lists each ready pod here.
- **`proxy_set_header Host $host;`**: passes the client's host name on. By default, nginx sends the upstream's name, `docs`, as the `Host`. Controllers keep the client's host so that apps see the name they were called by.
- **`location = /docs`**: the exact element `/docs`.
- **`location /docs/`**: everything below it. Together, the two locations are the Prefix path `/docs`.
- **`location /`**: everything else on this host.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until curl -sS -m 10 http://www.example.test/docs 2>/dev/null | grep -q app2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /docs /docs/ /docs/intro /docsearch /DOCS /; do printf '%-12s %s\n' "$p" "$(curl -sS -m 10 http://www.example.test$p | jq -r '.app + " " + .path')"; done
/docs        app2 /docs
/docs/       app2 /docs/
/docs/intro  app2 /docs/intro
/docsearch   app1 /docsearch
/DOCS        app1 /DOCS
/            app1 /
```
<!-- capture: /docs, /docs/ and /docs/intro reach app2; /docsearch, /DOCS and / reach app1 -->

- **The loop before the table** polls until the reload has taken effect, up to ten seconds: `nginx -s reload` returns before the new workers serve.
- **`jq -r '.app + " " + .path'`** prints which labapp answered and the path it received. `proxy_pass` with no URI passes the path on unchanged.
- **`/docsearch` goes to app1**: it is not below the element `/docs`, so the Prefix rule does not match it, and neither do the two locations.
- **`/DOCS` goes to app1**: Ingress paths are case-sensitive, and so are nginx's prefix locations on Linux.

Now drop the exact location and ask for `/docs` again:

```console runnable
$ sudo sed -i '/location = \/docs/d' /etc/nginx/conf.d/site.conf && sudo nginx -t -q && sudo nginx -s reload
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/docs | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test/docs
301 http://www.example.test/docs/
```
<!-- capture: 301 with the slash appended -->

- **`sed -i '/location = \/docs/d'`** deletes the line holding the exact location. `nginx -t -q` tests quietly, printing only errors.
- **`-w '%{http_code} %{redirect_url}\n'`**: curl prints the status and the URL from the `Location` header, which it does not follow without `-L`.

This is nginx's special processing for prefix locations, from the `location` docs: "If a location is defined by a prefix string that ends with the slash character, and requests are processed by one of proxy_pass, fastcgi_pass, uwsgi_pass, scgi_pass, memcached_pass, or grpc_pass ... In response to a request with URI equal to this string, but without the trailing slash, a permanent redirect with the code 301 will be returned to the requested URI with the slash appended." The cure is the exact location you just deleted. Remember this 301: ingress-nginx sent it too, Gateway API implementations do not, and [the last lesson](gateway-fabric-and-migrating) lists it among the surprises of a migration.

Clean up before the task:

```console runnable
$ sudo rm /etc/nginx/conf.d/site.conf; sudo nginx -s reload
```

```mistakes
- **`location /api` for a Prefix path.** It also matches `/apix` and `/api-old`. Write `location = /api` and `location /api/`.
- **`location /api/` alone.** It catches `/api` with a 301 to `/api/` instead of serving it.
- **An Exact path and a Prefix path with the same value, translated separately.** nginx refuses two `location = /api` blocks as a duplicate. Exact wins the tie, so the Prefix gets only `location /api/`.
- **`server_name *.example.test` for a wildcard host.** nginx's wildcard matches several labels; the Ingress one matches exactly one. Use a regular expression.
- **An Ingress with no controller.** The object is stored and does nothing; check that its class names a controller that runs.
- **A Service of type `LoadBalancer` for every app.** That is one cloud load balancer each, with no host or path routing; one Ingress or Gateway in front is the point.
```

## Practice

```quiz
id: kt-prefix
question: "An Ingress path is `/api` with `pathType: Prefix`. Which request paths does it match? Choose all that apply."
options:
  - text: "`/api`"
    correct: true
  - text: "`/api/`"
    correct: true
  - text: "`/api/orders`"
    correct: true
  - "`/apix`"
  - "`/API/orders`"
explain: "Prefix matching is element by element, split by `/`, and case-sensitive: `/apix` is a different element, and `/API` a different spelling."
```

```quiz
id: kt-no-controller
question: "You create an Ingress in a cluster where no controller handles its class. What happens to requests for its host?"
options:
  - "Kubernetes routes them with kube-proxy"
  - "The API server refuses the Ingress"
  - text: "Nothing: the object is stored, and nothing in the cluster acts on it"
    correct: true
  - "They go to the default back end"
explain: "The docs say it outright: \"Only creating an Ingress resource has no effect.\" A controller has to watch it and configure a proxy."
```

```quiz
id: kt-nodeport
question: "Which type of Service opens the same port, from 30000-32767 by default, on every node's IP?"
options:
  - "`ClusterIP`"
  - text: "`NodePort`"
    correct: true
  - "`ExternalName`"
  - "`Headless`"
explain: "A `LoadBalancer` Service builds on node ports too: the cloud's load balancer sends traffic to them."
```

```quiz
id: kt-wildcard
question: "An Ingress rule has `host: \"*.example.test\"`. You translate it to `server_name *.example.test;`. Which request is routed differently from the Ingress?"
options:
  - "`www.example.test`"
  - text: "`a.b.example.test`: nginx's wildcard matches it, the Ingress's does not"
    correct: true
  - "`example.test`: nginx's wildcard matches it, the Ingress's does not"
  - "None; they are the same"
explain: "An Ingress wildcard covers exactly one label. nginx's covers several, so `~^[^.]+\\.example\\.test$` is the faithful translation."
```

```quiz
id: kt-301
question: "A controller writes only `location /docs/ { proxy_pass http://docs; }` for a path. What does a request for `/docs` get from nginx?"
options:
  - "404, since `/docs` does not start with `/docs/`"
  - text: "301 to `/docs/`, nginx's special processing for a prefix location that ends in a slash and proxies"
    correct: true
  - "The response of `/docs/`, through an internal redirect"
  - "The response of `location /`"
explain: "An exact location for `/docs` is the cure, and it is how a Prefix path should be translated anyway."
```

```task
id: kt-ingress-by-hand
title: Route like the shop's Ingress
goal: |
  `~/lab/k8s/shop-ingress.yaml` is an Ingress for `shop.example.test`. Its comment line says which lab back end plays each Service. Write the nginx configuration that routes exactly as the Ingress does, in `/etc/nginx/conf.d/shop.conf`, and apply it with a reload:

  - `/api` and everything below it, but not `/apix`, goes to the Service `api`.
  - `/healthz` and nothing else goes to `status`.
  - Everything else goes to `web`.
setup: |
  mkdir -p /home/learner/lab/k8s
  nlab backends 3 > /dev/null
  tee /home/learner/lab/k8s/shop-ingress.yaml > /dev/null <<'EOF'
  # Services: web is app1 (127.0.0.1:8081), api is app2 (127.0.0.1:8082), status is app3 (127.0.0.1:8083)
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
            - path: /api
              pathType: Prefix
              backend:
                service:
                  name: api
                  port:
                    number: 80
            - path: /healthz
              pathType: Exact
              backend:
                service:
                  name: status
                  port:
                    number: 80
            - path: /
              pathType: Prefix
              backend:
                service:
                  name: web
                  port:
                    number: 80
  EOF
hints:
  - "One `server` with `server_name shop.example.test;` and one `upstream` per Service."
  - "A Prefix path is two locations: `location = /api` and `location /api/`. An Exact path is one `location = ...`."
  - "Check every case with `curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\\n' http://shop.example.test/PATH`."
checks:
  - name: "/api and /api/orders go to api (app2)"
    run: for p in /api /api/orders; do curl -sS -m 5 -o /dev/null -w '%{http_code} %header{x-app} ' "http://shop.example.test$p" 2>&1; done
    expect: "200 app2 200 app2"
    within: 30
  - name: "/apix is not under /api, so it goes to web (app1)"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %header{x-app}' http://shop.example.test/apix 2>&1
    expect: "200 app1"
  - name: "/healthz goes to status (app3), /healthz/x does not"
    run: for p in /healthz /healthz/x; do curl -sS -m 5 -o /dev/null -w '%{http_code} %header{x-app} ' "http://shop.example.test$p" 2>&1; done
    expect: "200 app3 200 app1"
  - name: "/ goes to web (app1)"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %header{x-app}' http://shop.example.test/ 2>&1
    expect: "200 app1"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream web    { server 127.0.0.1:8081; }
  upstream api    { server 127.0.0.1:8082; }
  upstream status { server 127.0.0.1:8083; }

  server {
      listen 80;
      server_name shop.example.test;

      proxy_set_header Host $host;

      location = /api     { proxy_pass http://api; }
      location /api/      { proxy_pass http://api; }
      location = /healthz { proxy_pass http://status; }
      location /          { proxy_pass http://web; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
