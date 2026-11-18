---
id: ingress-nginx-and-its-retirement
title: "ingress-nginx, IngressNightmare and the retirement"
summary: "How the Kubernetes project's own controller worked: a Go template rendered into nginx.conf, Lua that changed back ends without a reload, and annotations such as rewrite-target and use-regex, which turn the paths of a whole host into case-insensitive regular expressions. Then snippets, the annotations that let anyone who could write an Ingress write nginx configuration, and IngressNightmare, the 2025 vulnerabilities that made the admission webhook's nginx -t into remote code execution. Last, the retirement: announced on 2025-11-11 and archived on 2026-03-24, what still works, what will never come, and what users have to do now."
minutes: 45
objectives:
  - "Describe how ingress-nginx turned API objects into nginx configuration, and what its Lua balancer changed without a reload"
  - "Write the nginx configuration that a rewrite-target Ingress with TLS became, regex location, rewrite and redirect included"
  - "Explain why use-regex and rewrite-target change every path of a host, and predict which regex location wins"
  - "Explain why snippets were dangerous and how IngressNightmare reached code execution through nginx -t"
  - "State the retirement's dates and terms, and the steps a team that runs ingress-nginx takes now"
sources:
  - title: "ingress-nginx: How it works"
    url: https://kubernetes.github.io/ingress-nginx/how-it-works/
  - title: "ingress-nginx: Rewrite"
    url: https://kubernetes.github.io/ingress-nginx/examples/rewrite/
  - title: "ingress-nginx: Ingress path matching"
    url: https://kubernetes.github.io/ingress-nginx/user-guide/ingress-path-matching/
  - title: "ingress-nginx: ConfigMap"
    url: https://kubernetes.github.io/ingress-nginx/user-guide/nginx-configuration/configmap/
  - title: "Kubernetes blog: Ingress-nginx CVE-2025-1974, What You Need to Know (2025-03-24)"
    url: https://kubernetes.io/blog/2025/03/24/ingress-nginx-cve-2025-1974/
  - title: "Wiz Research: IngressNightmare"
    url: https://www.wiz.io/blog/ingress-nginx-kubernetes-vulnerabilities
  - title: "Kubernetes blog: Ingress NGINX Retirement, What You Need to Know (2025-11-11)"
    url: https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/
  - title: "Kubernetes blog: Ingress NGINX, Statement from the Kubernetes Steering and Security Response Committees (2026-01-29)"
    url: https://kubernetes.io/blog/2026/01/29/ingress-nginx-statement/
  - title: "Google Open Source blog: The end of an era, transitioning away from ingress-nginx (2026-02-12)"
    url: https://opensource.googleblog.com/2026/02/the-end-of-an-era-transitioning-away-from-ingress-nginx.html
  - title: "Kubernetes blog: Before You Migrate, Five Surprising Ingress-NGINX Behaviors (2026-02-27)"
    url: https://kubernetes.io/blog/2026/02/27/ingress-nginx-before-you-migrate/
  - title: "GitHub: kubernetes/ingress-nginx (archived)"
    url: https://github.com/kubernetes/ingress-nginx
  - title: "nginx: the rewrite directive"
    url: https://nginx.org/en/docs/http/ngx_http_rewrite_module.html#rewrite
---

ingress-nginx was the Kubernetes project's own Ingress controller, in the `kubernetes/ingress-nginx` repository. For years it was the controller of the documentation, the tutorials and most clusters: the Steering Committee's statement of January 2026 puts it in "about half of cloud native environments", from Datadog's research. Since 2026-03-24 its repository is archived. This lesson shows how it worked, with the nginx configuration it wrote, then the features that brought it down, and what its retirement means.

## A template, a model and Lua

The controller runs in the same pod as nginx. Its loop is the one [the first lesson](traffic-into-a-cluster) described, with two details that matter:

- **One file from one template.** Informers tell it about every change to Ingresses, Services, EndpointSlices, Secrets and its ConfigMap. Its docs: "on every change, we have to rebuild a new model from scratch", and "the final representation of the NGINX configuration is generated from a Go template", `nginx.tmpl`, using the model as input. When the new file differs from the running one, nginx reloads.
- **No reload for back ends.** Pods come and go much more often than Ingresses change. Their addresses go "to a Lua handler running inside Nginx using HTTP POST request ... This way we avoid reloading Nginx on endpoint changes." The nginx in the image is built with lua-nginx-module, OpenResty's Lua module. Every location proxies to one upstream whose real server a Lua balancer picks from the addresses it was given, per request.

So ingress-nginx read EndpointSlices and balanced over the pods itself, without the Service's cluster IP. Its last release, v1.15.1, ships nginx 1.27.1.

A host's server in the generated file looks roughly like this sketch, shortened from thousands of lines:

```nginx
upstream upstream_balancer {
    server 0.0.0.1;                 # a placeholder: Lua picks the real address
    balancer_by_lua_block {
        balancer.balance()
    }
}

server {
    server_name shop.example.test;
    listen 80;
    listen 443 ssl;

    location ~* "^/catalog(/|$)(.*)" {
        rewrite "(?i)/catalog(/|$)(.*)" /$2 break;
        proxy_pass http://upstream_balancer;
    }
}
```

- **`balancer_by_lua_block`**: a lua-nginx-module directive. It runs Lua code to choose the server for each request, so the address list can change with no reload.
- **`location ~* "^/catalog(/|$)(.*)"`**: a case-insensitive regular-expression location, which is what the annotations below produce.
- **`rewrite ... /$2 break;`**: the rewrite-target annotation, with the location's pattern repeated so that its captures are set.

## Annotations

An Ingress has fields for hosts, paths, back ends and TLS, and nothing else. Every other setting went into `metadata.annotations`, string keys and string values under the controller's own prefix, `nginx.ingress.kubernetes.io/`. That is why numbers and booleans are quoted in them: `"true"`, `"30"`. A few common ones, with the nginx they became:

| Annotation | nginx |
| --- | --- |
| `rewrite-target: /$2` | `rewrite` with `break` to the target, from the path's captures |
| `use-regex: "true"` | The paths become regular-expression locations, `~*` |
| `ssl-redirect` | True by default when the Ingress has `tls`: plain HTTP gets a 308 to https |
| `force-ssl-redirect: "true"` | The same redirect when TLS is terminated in front of the controller |
| `app-root: /app1` | `/` answers a 302 to `/app1` |
| `permanent-redirect: URL` | `return 301 URL` |
| `proxy-body-size: 8m` | `client_max_body_size 8m` |
| `proxy-read-timeout: "60"` | `proxy_read_timeout 60s` |
| `upstream-vhost: NAME` | `proxy_set_header Host NAME` |
| `whitelist-source-range: CIDR,...` | `allow` lines and a `deny all` |
| `auth-url: URL` | `auth_request` to a location that proxies to that URL |
| `canary: "true"`, `canary-by-header`, `canary-weight` | This Ingress's back end takes the requests with a header, or a share of all of them, from the main Ingress for the same host and path |

The rewrite example from ingress-nginx's docs:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  annotations:
    nginx.ingress.kubernetes.io/use-regex: "true"
    nginx.ingress.kubernetes.io/rewrite-target: /$2
  name: rewrite
  namespace: default
spec:
  ingressClassName: nginx
  rules:
  - host: rewrite.bar.com
    http:
      paths:
      - path: /something(/|$)(.*)
        pathType: ImplementationSpecific
        backend:
          service:
            name: http-svc
            port:
              number: 80
```

- **`path: /something(/|$)(.*)`** is a regular expression, which is allowed because `pathType` is `ImplementationSpecific`. `(/|$)` is the first capture: a slash, or the end of the path. `(.*)` is the second capture: the rest.
- **`rewrite-target: /$2`** sends the back end a slash and the second capture. `rewrite.bar.com/something` goes to the back end as `/`, `/something/` as `/`, and `/something/new` as `/new`. Since version 0.22.0, the parts to carry over must be captures; older versions appended the rest of the path by themselves.

## Regex mode is per host

The path-matching page states the rule that surprised people the most: "If the use-regex OR rewrite-target annotation is used on any Ingress for a given host, then the case insensitive regular expression location modifier will be enforced on ALL paths for a given host." Several consequences follow, and the Kubernetes blog's migration guide lists them:

- **Regex paths are prefixes, and case-insensitive.** The location is `~* "^PATH"`, anchored at the start only, so `/[A-Z]{3}` matches `/uuid` and `/headers`.
- **One Ingress changes its neighbours.** Every Ingress for the same host, from any team and any namespace, has its paths turned into such regexes. An Exact `/Header` then matches `/headers/anything`.
- **`rewrite-target` implies `use-regex`**, with the same effect, even when nobody wrote `use-regex`.
- **The longest pattern wins, not the best match.** Paths are sorted by descending length, and nginx takes the first regex location that matches. The docs' own warning: `/foo/bar/[A-Z0-9]{3}` is checked before `/foo/bar/bar`, so it catches `/foo/bar/bar`.

You can watch it on the node. Here is the configuration that these rules give for three paths on one host: an Ingress with `use-regex` and the path `/[A-Z]{3}` (app2), and another team's Ingress with an Exact `/Header` (app3) and a Prefix `/` (app1):

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/regex.conf > /dev/null <<'EOF'
# regex mode for www.example.test: every path as ~* "^PATH", longest first
server {
    listen 80;
    server_name www.example.test;

    location ~* "^/[A-Z]{3}" { proxy_pass http://127.0.0.1:8082; }   # use-regex, /[A-Z]{3}
    location ~* "^/Header"   { proxy_pass http://127.0.0.1:8083; }   # Exact /Header
    location ~* "^/"         { proxy_pass http://127.0.0.1:8081; }   # Prefix /
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload
$ i=0; until curl -sS -m 10 http://www.example.test/uuid 2>/dev/null | grep -q app2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /uuid /UUID/x /ab /Header /headers /x1; do printf '%-9s %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://www.example.test$p)"; done
/uuid     app2
/UUID/x   app2
/ab       app1
/Header   app2
/headers  app2
/x1       app1
```
<!-- capture: /Header and /headers both answer app2; /ab and /x1 answer app1 -->

- **`/uuid` and `/UUID/x`** go to app2: three letters, any case, and anything after them.
- **`/ab` and `/x1`** fail `[A-Z]{3}` and `^/Header`, and `^/` takes them.
- **`/Header` never reaches app3.** It is also three letters, and the longer pattern is checked first. The team that wrote the Exact path cannot see why from its own Ingress.

```console runnable
$ sudo rm /etc/nginx/conf.d/regex.conf; sudo nginx -s reload
```

The Gateway API never turns an Exact or a prefix match into a regex. A migration that keeps the paths as written therefore changes routing wherever this mode was on. [The last lesson](gateway-fabric-and-migrating) goes through the five behaviours to check.

## Snippets

The annotations covered the common directives, and users wanted the rest. Snippets gave it to them: `nginx.ingress.kubernetes.io/configuration-snippet` pasted raw nginx configuration into the path's location, and `server-snippet` into the host's server block. Any user who could create an Ingress could thus write nginx configuration. That configuration ran in a pod whose service account could read the cluster's Secrets:

```yaml
metadata:
  annotations:
    nginx.ingress.kubernetes.io/server-snippet: |
      location /token {
          alias /var/run/secrets/kubernetes.io/serviceaccount/token;
      }
```

- **`alias`** serves the file at that path. Here it is the controller's own service-account token, which any client of the Ingress could then read and use against the API.

The controller closed this in steps, and its ConfigMap now has two settings:

- **`allow-snippet-annotations`** is `false` by default. Its docs recommend "enabling this option only if you TRUST users with permission to create Ingress objects".
- **`annotations-risk-level`** is `High` by default, on a scale of `Critical`, `High`, `Medium` and `Low`. Annotations rated above it are refused, and the snippets are rated `Critical`.

The retirement post names snippets as the root problem: "Yesterday's flexibility has become today's insurmountable technical debt."

## IngressNightmare

On 2025-03-24, the Kubernetes Security Response Committee published five vulnerabilities, found by Wiz Research, who named them IngressNightmare:

| CVE | What |
| --- | --- |
| CVE-2025-1974 (CVSS 9.8) | The validating admission webhook can be reached from anything on the pod network, with no credentials |
| CVE-2025-24514 | Configuration injection through the `auth-url` annotation |
| CVE-2025-1097 | Configuration injection through `auth-tls-match-cn` |
| CVE-2025-1098 | Configuration injection through the mirror annotations' UID |
| CVE-2025-24513 | A path traversal through the auth secret's file name |

How the pieces fit, from Wiz's write-up:

1. **The admission webhook runs `nginx -t`.** To refuse a broken Ingress before it is stored, the controller rendered a candidate `nginx.conf` with the new object in it, and tested it with `nginx -t`.
2. **Anyone in the cluster could call it.** The webhook listened on the pod network with no authentication (CVE-2025-1974), so any pod could send it an Ingress to "review", without ever creating one.
3. **The injections put directives into the candidate file.** An annotation value with a newline and a closing quote ended the line the template meant to write, and started directives of the attacker's choice.
4. **`nginx -t` is not a dry run of everything.** It parses the file and sets up what the directives ask for. `load_module` cannot be injected, since it must come before everything else, but the `ssl_engine` directive loads an OpenSSL engine, a shared library, from a path, at configuration time.
5. **nginx itself delivered the library.** A request body larger than the client body buffer, 8 KB here, goes to a temporary file. nginx deletes the file and keeps it open, so it stays reachable as `/proc/PID/fd/N` for as long as the upload is held open. The injected `ssl_engine` pointed there.

The result was code execution in the controller's pod, with its service account. The Kubernetes blog: "By default, ingress-nginx has access to all Secrets cluster-wide, so this can often lead to complete cluster takeover by any user or entity that has permission to create an Ingress." Wiz reported about 43% of cloud environments as vulnerable, and over 6,500 clusters with the webhook exposed to the internet. Those are figures from a vendor's own research.

The fix came in ingress-nginx v1.12.1 and v1.11.5. Where an upgrade had to wait, the advice was to turn the webhook off: with Helm, `controller.admissionWebhooks.enabled=false`. By hand, delete the ValidatingWebhookConfiguration `ingress-nginx-admission` and remove `--validating-webhook` from the controller's arguments.

The lesson for nginx anywhere: `nginx -t` reads files, loads libraries and opens certificates, as root. Never test a configuration that someone you do not trust could write, and keep generated configuration away from raw user input ([[hardening-nginx]]).

## The retirement

On 2025-11-11, the Kubernetes SRC announced the end, in "Ingress NGINX Retirement: What You Need to Know":

- **The dates.** "Best-effort maintenance will continue until March 2026. Afterward, there will be no further releases, no bugfixes, and no updates to resolve any security vulnerabilities that may be discovered."
- **What keeps working.** "Existing deployments of Ingress NGINX will not be broken. Existing project artifacts such as Helm charts and container images will remain available." The repositories would "be made read-only and left available for reference".
- **Why.** The snippets debt; maintenance by "one or two people doing development work on their own time"; and InGate, the planned replacement, which never matured and is retired too.
- **The advice.** "begin migration to Gateway API or another Ingress controller immediately".

On 2026-01-29, the Steering Committee and the SRC repeated it in an unusual joint statement. Two lines from it:

- "None of the available alternatives are direct drop-in replacements."
- "choosing to remain with Ingress NGINX after its retirement leaves you and your users vulnerable to attack."

On 2026-03-24, the repository was archived: "This repository was archived by the owner on Mar 24, 2026. It is now read-only." Its last supported release is v1.15.1 (Helm chart 4.15.1), for Kubernetes 1.31 to 1.35, with nginx 1.27.1.

What the retirement does not mean, as Google's open-source blog spelled out:

- **The Ingress API is not going away.** It is "feature-frozen" and "still available in Kubernetes with no immediate plans for deprecation or removal".
- **F5's NGINX Ingress Controller is a different project and is unaffected.** It "will continue to be maintained", which the next lesson shows.

### What a team running ingress-nginx does now

1. **Find it.** The retirement post gives the command. There is no cluster here to run it in:

   ```console
   $ kubectl get pods --all-namespaces --selector app.kubernetes.io/name=ingress-nginx
   ```

   Any pod it lists is an ingress-nginx controller. `--all-namespaces` (or `-A`) searches every namespace, and `--selector` (or `-l`) matches the label that its Helm chart and manifests set.
2. **Take inventory.** List every annotation in use, every snippet, and the ConfigMap's settings. Note which hosts run in regex mode.
3. **Choose where to go.**
   - **A Gateway API implementation**, which is what the Kubernetes project recommends ([the fourth lesson](the-gateway-api)).
   - **Another Ingress controller**, which keeps the Ingress objects: F5's NGINX Ingress Controller has a migration guide, and Traefik has a provider that reads ingress-nginx's annotations.
4. **Convert, then test.** ingress2gateway converts the Ingresses and many annotations, and reports the rest. The five behaviours in the last lesson tell you what to test.
5. **Until the switch:** keep snippets off, keep the admission webhook unreachable from anything but the API server, and remember that no fix will come for the next vulnerability.

```mistakes
- **Thinking an Exact path is exact under ingress-nginx.** With `use-regex` or `rewrite-target` anywhere on the host, it is a case-insensitive regex prefix.
- **A rewrite-target with no captures in the path.** Since 0.22.0, nothing is appended for you; `/$2` needs `(.*)` in the path.
- **Repeating a location's regex captures with `rewrite ^`.** A new regex resets the captures. Repeat the pattern, as the controller did, or capture in the `rewrite` itself.
- **Turning on `allow-snippet-annotations` for convenience.** It gives every Ingress author nginx configuration in a pod that can read Secrets.
- **Testing untrusted configuration with `nginx -t`.** It loads what the file names, as IngressNightmare's `ssl_engine` showed.
- **Waiting because "it still works".** It does, and every vulnerability found from now on stays open.
```

## Practice

```quiz
id: in-rewrite
question: "An ingress-nginx Ingress has the path `/something(/|$)(.*)` and `rewrite-target: /$2`. What path does the back end receive for `/something/new?x=1`?"
options:
  - "`/something/new?x=1`"
  - text: "`/new?x=1`"
    correct: true
  - "`/new`, without the query"
  - "`/$2`"
explain: "`$2` is the second capture, `new`; the query string is kept, as nginx's `rewrite` keeps it when the replacement has no `?`."
```

```quiz
id: in-regex-host
question: "Team A adds `use-regex: \"true\"` to its Ingress for `shop.example.test`. Team B's Ingress for the same host has an Exact path `/status`. What does `/status/old` do now?"
options:
  - "404, since the Exact path does not match it"
  - text: "It goes to team B's back end: every path of the host is now a case-insensitive regex prefix"
    correct: true
  - "It goes to team A's back end"
  - "The controller refuses team A's Ingress"
explain: "Regex mode applies to all paths of a host across all Ingresses, and the location is `~* \"^/status\"`."
```

```quiz
id: in-lua
question: "Why did ingress-nginx not reload nginx when a pod of a Service was added or removed?"
options:
  - "Because nginx resolves the Service's name at run time"
  - text: "Because the controller posted the new addresses to a Lua handler inside nginx, and a Lua balancer picked from them per request"
    correct: true
  - "Because it proxied to the Service's cluster IP"
  - "Because NGINX Plus's API changed the upstream"
explain: "The how-it-works page: \"This way we avoid reloading Nginx on endpoint changes.\" Changes to Ingresses still meant a new file and a reload."
```

```quiz
id: in-nightmare
question: "In IngressNightmare, which step ran the attacker's code?"
options:
  - "A snippet annotation that the controller accepted"
  - "nginx serving a request for an injected location"
  - text: "The admission webhook's `nginx -t` on a candidate file in which an injected `ssl_engine` loaded a shared library"
    correct: true
  - "A buffer overflow in nginx's HTTP parser"
explain: "`nginx -t` sets up what the file asks for. The library itself came in as a request body that nginx buffered to a deleted but still open temporary file."
```

```quiz
id: in-retired
question: "Which statements about ingress-nginx's retirement are true? Choose all that apply."
options:
  - text: "It was announced on 2025-11-11, and the repository was archived on 2026-03-24"
    correct: true
  - text: "Existing deployments keep running, and the images and charts stay available"
    correct: true
  - text: "No further releases come, security fixes included"
    correct: true
  - "The Ingress API was removed from Kubernetes at the same time"
  - "F5's NGINX Ingress Controller was retired with it"
explain: "The Ingress API is frozen, not removed, and F5's controller is a separate project that is still maintained."
```

```quiz
id: in-snippets
question: "In the last releases of ingress-nginx, what is `allow-snippet-annotations` set to by default?"
options:
  - "`true`, with snippets checked by `nginx -t`"
  - text: "`false`, and the snippets are also rated `Critical`, above the default `annotations-risk-level` of `High`"
    correct: true
  - "`true` for the server snippet only"
  - "There is no such setting"
explain: "Either setting alone keeps snippets out; the docs ask you to enable them only if you trust everyone who can create an Ingress."
```

```task
id: in-catalog
title: The catalog Ingress, by hand
goal: |
  `~/lab/k8s/catalog-ingress.yaml` is an ingress-nginx Ingress with `rewrite-target`, `use-regex` and TLS. Its first line says which lab back end plays the Service, and `nlab cert` has made the certificate that the Secret would hold. Write the nginx configuration that ingress-nginx would have built from it, in `/etc/nginx/conf.d/catalog.conf`, and apply it with a reload:

  - Over HTTPS, `shop.example.test/catalog/ANYTHING` reaches app1 as `/ANYTHING`, with the query string kept, in any case: `/CATALOG/x` counts too.
  - `/catalog` alone reaches app1 as `/`. `/catalogue` and `/` are not this Ingress's, so they get 404, the answer of ingress-nginx's default back end.
  - Plain HTTP gets the redirect that ingress-nginx adds when an Ingress has TLS: a 308 to the same URL on https.
setup: |
  mkdir -p /home/learner/lab/k8s
  nlab backends 1 > /dev/null
  nlab cert shop.example.test > /dev/null
  tee /home/learner/lab/k8s/catalog-ingress.yaml > /dev/null <<'EOF'
  # Service catalog is app1 (127.0.0.1:8081); Secret shop-tls is ~/lab/certs/shop.example.test.crt and .key
  apiVersion: networking.k8s.io/v1
  kind: Ingress
  metadata:
    name: catalog
    namespace: shop
    annotations:
      nginx.ingress.kubernetes.io/use-regex: "true"
      nginx.ingress.kubernetes.io/rewrite-target: /$2
  spec:
    ingressClassName: nginx
    tls:
      - hosts:
          - shop.example.test
        secretName: shop-tls
    rules:
      - host: shop.example.test
        http:
          paths:
            - path: /catalog(/|$)(.*)
              pathType: ImplementationSpecific
              backend:
                service:
                  name: catalog
                  port:
                    number: 80
  EOF
hints:
  - "Two servers for `shop.example.test`: one on port 80 that only redirects with `return 308 https://$host$request_uri;`, one with `listen 443 ssl;` and the certificate from `~/lab/certs`."
  - "A regex location `location ~* \"^/catalog(/|$)(.*)\"`, and in it `rewrite \"(?i)^/catalog(/|$)(.*)\" /$2 break;` before `proxy_pass`. A `location / { return 404; }` takes the rest."
  - "Test with `curl -sS -m 10 'https://shop.example.test/catalog/shoes?size=42' | jq -r '.path + \" \" + .query'`."
checks:
  - name: "https://shop.example.test/catalog/shoes?size=42 reaches app1 as /shoes?size=42"
    run: "curl -sS -m 5 'https://shop.example.test/catalog/shoes?size=42' 2>&1 | jq -r '.app + \" \" + .path + \" \" + .query' 2>&1"
    expect: "app1 /shoes size=42"
    within: 30
  - name: "The match ignores case: /CATALOG/Shoes reaches app1 as /Shoes"
    run: "curl -sS -m 5 'https://shop.example.test/CATALOG/Shoes' 2>&1 | jq -r '.app + \" \" + .path' 2>&1"
    expect: "app1 /Shoes"
  - name: "/catalog alone reaches app1 as /"
    run: "curl -sS -m 5 'https://shop.example.test/catalog' 2>&1 | jq -r '.app + \" \" + .path' 2>&1"
    expect: "app1 /"
  - name: "/catalogue and / get 404"
    run: for p in /catalogue /; do curl -sS -m 5 -o /dev/null -w '%{http_code} ' "https://shop.example.test$p" 2>&1; done
    expect: "404 404"
  - name: "Plain HTTP gets a 308 to the same URL on https"
    run: curl -sS -m 5 -o /dev/null -w '%{http_code} %{redirect_url}' 'http://shop.example.test/catalog/shoes?size=42' 2>&1
    expect: "308 https://shop.example.test/catalog/shoes?size=42"
solution: |
  sudo tee /etc/nginx/conf.d/catalog.conf > /dev/null <<'EOF'
  upstream catalog { server 127.0.0.1:8081; }

  server {
      listen 80;
      server_name shop.example.test;
      return 308 https://$host$request_uri;
  }

  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      proxy_set_header Host $host;

      location ~* "^/catalog(/|$)(.*)" {
          rewrite "(?i)^/catalog(/|$)(.*)" /$2 break;
          proxy_pass http://catalog;
      }

      location / {
          return 404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
