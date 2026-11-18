---
id: what-a-cdn-does
title: "What a CDN does"
summary: "A CDN is a network of reverse proxies with caches in hundreds of places, standing between the visitor and your nginx. See what its points of presence, anycast or DNS steering, edge TLS, request collapsing and tiered caches change at the origin, which software the big CDNs run (Cloudflare moved from nginx to Pingora and FL2, Fastly's VCL grew out of Varnish), play an edge on the node to read the headers an origin receives, then build and fix the redirect loop that a Flexible TLS mode and an origin's own HTTPS redirect make together."
minutes: 35
objectives:
  - "Describe a CDN's points of presence, anycast or DNS steering, edge TLS, request collapsing and tiered caching, and what each changes at the origin"
  - "Name what Cloudflare, Fastly, Akamai, AWS CloudFront, Google Cloud CDN, Azure Front Door and Bunny run, where it is public"
  - "Log the headers a CDN adds on the way to the origin: X-Forwarded-For, X-Forwarded-Proto, Via, CDN-Loop and a request ID"
  - "Explain Cloudflare's encryption modes, and why Flexible plus an origin's HTTPS redirect loops"
  - "Fix the loop at the origin by trusting X-Forwarded-Proto only from the CDN's addresses, and know the better fix"
sources:
  - title: "Cloudflare: Tiered Cache"
    url: https://developers.cloudflare.com/cache/how-to/tiered-cache/
  - title: "Cloudflare: Default cache behavior (request collapsing)"
    url: https://developers.cloudflare.com/cache/concepts/default-cache-behavior/
  - title: "Cloudflare blog: How we built Pingora, the proxy that connects Cloudflare to the Internet (2022)"
    url: https://blog.cloudflare.com/how-we-built-pingora-the-proxy-that-connects-cloudflare-to-the-internet/
  - title: "Cloudflare blog: Cloudflare just got faster and more secure, powered by Rust (FL2, 2025)"
    url: https://blog.cloudflare.com/20-percent-internet-upgrade/
  - title: "Cloudflare: HTTP headers"
    url: https://developers.cloudflare.com/fundamentals/reference/http-headers/
  - title: "Cloudflare: Encryption modes"
    url: https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/
  - title: "Cloudflare: Flexible encryption mode"
    url: https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/flexible/
  - title: "Cloudflare: ERR_TOO_MANY_REDIRECTS"
    url: https://developers.cloudflare.com/ssl/troubleshooting/too-many-redirects/
  - title: "Fastly: About Fastly VCL"
    url: https://www.fastly.com/documentation/guides/full-site-delivery/fastly-vcl/about-fastly-vcl/
  - title: "Fastly: About the Compute platform"
    url: https://www.fastly.com/documentation/guides/compute/about-the-compute-platform/
  - title: "Fastly: Shielding"
    url: https://www.fastly.com/documentation/guides/concepts/shielding/
  - title: "Fastly: Fastly-FF header"
    url: https://www.fastly.com/documentation/reference/http/http-headers/Fastly-FF/
  - title: "Akamai: Tiered Distribution"
    url: https://techdocs.akamai.com/property-mgr/docs/tiered-distribution
  - title: "AWS: How CloudFront delivers content"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/HowCloudFrontWorks.html
  - title: "AWS: CloudFront Origin Shield"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/origin-shield.html
  - title: "Google Cloud: Cloud CDN overview"
    url: https://cloud.google.com/cdn/docs/overview
  - title: "Microsoft: What is Azure Front Door?"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-overview
  - title: "Microsoft: Azure Front Door HTTP headers"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-http-headers-protocol
  - title: "Pingora on GitHub: a Rust framework to build networked systems"
    url: https://github.com/cloudflare/pingora
  - title: "RFC 8586: Loop Detection in Content Delivery Networks (CDN-Loop)"
    url: https://www.rfc-editor.org/rfc/rfc8586.html
  - title: "W3Techs: Usage statistics of web servers"
    url: https://w3techs.com/technologies/overview/web_server
  - title: "nginx: proxy_bind"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_bind
  - title: "nginx: Module ngx_http_geo_module"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html
---

## Between the visitor and nginx

Every module so far had a visitor talking to nginx, perhaps through one load balancer. In production a large share of sites put a **content delivery network** in front: a provider's network of reverse proxies with caches, spread over hundreds of places, that answers for your domain. Your nginx becomes the **origin**, the server the CDN fetches from when it has no copy. The share is large enough to show in the surveys: W3Techs, which records the server a site answers with, counts "Cloudflare Server" on 34.6% of the sites it knows in November 2026, ahead of nginx at 29.7%, because a site behind Cloudflare answers as Cloudflare whatever runs at its origin.

This module is about the services that take work off nginx, CDNs first and then the cloud load balancers, and about how nginx works behind them. The lab has no cloud account and no CDN, so the managed services are taught in prose, and every hands-on part is nginx on the node playing the origin, with a second nginx server playing the edge when one is needed.

What a CDN is made of:

- **Points of presence (POPs).** Data centres in many cities, each a fleet of proxies with disks and memory for the cache. A visitor's request lands on a nearby one, so the TCP and TLS handshakes cross a short distance instead of an ocean.
- **Getting to the nearest POP.** Two ways. **Anycast**: every POP announces the same IP addresses to the internet's routing (BGP), and each visitor's packets reach whichever POP the routers consider closest; Cloudflare works this way. **DNS steering**: the CDN's DNS answers each resolver with the address of a POP near it; AWS's docs for CloudFront say "DNS routes the request to the CloudFront POP (edge location) that can best serve the request".
- **TLS at the edge.** The visitor's TLS session ends at the POP, with a certificate for your name that the CDN holds. The POP opens a second connection to your origin, encrypted or not; that choice is the subject of the last part of this lesson.
- **A shared cache.** The POP answers from its cache when it can and asks the origin when it cannot. How long it keeps a copy is your origin's headers' business, the next lesson.
- **Request collapsing.** When many visitors ask one POP at once for something it does not have, it sends one request to the origin and makes the others wait for it. Cloudflare's docs call it a cache lock: "Only the first request is forwarded to the origin to fetch the asset." CloudFront does the same. nginx's own version is `proxy_cache_lock`, in [[proxy-caching]].
- **Tiers.** With hundreds of POPs, each one missing once is hundreds of requests. Every big CDN can put a second layer of cache between the POPs and the origin, so that only a few places ever fetch from it: Cloudflare's Tiered Cache divides its data centres into lower and upper tiers, and "only the upper-tier can ask the origin for content"; CloudFront has regional edge caches and, on top, Origin Shield, "an additional layer in the CloudFront caching infrastructure"; Fastly's shielding makes requests "funnel through a single, designated shield POP"; Akamai's Tiered Distribution retrieves content "from another tier of servers that are closer to your origin server".

```text
visitor --TLS--> POP (edge cache) --> upper tier / shield --> your nginx (origin) --> app
                 hundreds of these     a few of these          one address, many POPs behind it
```

What that changes at the origin, and what the rest of this module deals with:

- Every connection comes from the CDN, so `$remote_addr` is a CDN address and the visitor is in a header. The third lesson reads it.
- The origin gets far fewer requests, mostly misses and revalidations, from a small set of addresses. With tiers on, they come from the shield POPs only, and Cloudflare notes that Tiered Cache "concentrates connections to origin servers so they come from a small number of data centers".
- The CDN's protections (DDoS absorption, WAF, rate limits, bot rules) only cover traffic that goes through it. An origin anyone can reach directly is the hole; the fourth lesson locks it.
- Responses are now cached far from you, by rules you write in headers. A mistake in `Cache-Control` serves the wrong page from hundreds of POPs at once.

## What the big CDNs run

A CDN is nginx's competitor and, for years, often nginx itself. Where the providers publish it:

| CDN | What it is built on, where public |
| --- | --- |
| **Cloudflare** | Its request layer, FL, began on nginx with product logic in PHP, then ran for years on nginx with OpenResty and LuaJIT. In 2022 Cloudflare described Pingora, "a new HTTP proxy we've built in-house using Rust", which handles "almost every HTTP request that needs to interact with an origin server". In 2025 it described FL2, a Rust rewrite of FL on its Oxy framework, serving most customers, with the target to "turn off FL1 in early 2026". |
| **Fastly** | Its delivery service is configured in Fastly VCL, "a domain-specific programming language that evolved from the Varnish proxy cache". Its Compute platform runs your code "compiling your code to WebAssembly", on Wasmtime. |
| **Akamai** | Its own server software, the oldest of the large CDNs. It does not publish the internals the way Cloudflare and Fastly blog them; you configure it through Property Manager rules. |
| **AWS CloudFront** | Amazon's CDN: edge POPs, regional edge caches and Origin Shield, configured as distributions with cache behaviours and policies. |
| **Google Cloud CDN** | Not a separate network: it is caching switched on in the global external Application Load Balancer. A request "arrives at a GFE that is at the edge of Google's network" (a Google Front End), and the GFE uses Cloud CDN when the back end has it on. |
| **Azure Front Door** | Microsoft's CDN and global HTTP load balancer in one, with "more than 118 edge locations across 100 metro areas". |
| **Bunny** | bunny.net, a smaller CDN. Like the others it publishes its edge addresses as a list an origin can allowlist (`https://bunnycdn.com/api/system/edgeserverlist` returns them as JSON). |

Cloudflare's reasons for leaving nginx are worth reading as an nginx user, because they are the architecture this course taught. In the Pingora post: "in NGINX each request can only be served by a single worker", which balanced load badly across cores, and "the NGINX connection pool is per worker", so adding workers made connection reuse to origins worse. Pingora is multi-threaded with one shared pool, and in Cloudflare's own figures it "consumes about 70% less CPU and 67% less memory" than the old service, and for one customer raised connection reuse "from 87.1% to 99.92%". Those are a vendor's numbers about its own workload, which has hundreds of millions of origins; at one site's scale, a worker per core and an `upstream` pool with `keepalive` ([[upstreams-and-load-balancing]]) reuse connections well. Cloudflare has since published [Pingora](https://github.com/cloudflare/pingora) as open source: "a Rust framework to build fast, reliable and programmable networked systems", a library to build proxies with rather than a ready server you configure the way you configure nginx.

## What the origin receives

To see what an origin is sent, the lab needs an edge. A second `server` in the same nginx plays one: it takes HTTPS on port 443 for `shop.example.test` and fetches from the origin, a server on `127.0.0.1:8093`, the way a CDN POP does. In this module the CDN's published address range is **127.0.0.16/28**, the sixteen addresses 127.0.0.16 to 127.0.0.31: on Linux all of 127.0.0.0/8 is the machine itself, so nginx can connect from 127.0.0.20 and curl can send from 127.0.0.21, and both are "the CDN". Anything else, plain 127.0.0.1 included, is the internet. In a real configuration the range would be a provider's, such as 192.0.2.0/24 in examples.

First a certificate for the edge:

```console runnable
$ nlab cert shop.example.test
/home/learner/lab/certs/shop.example.test.crt and shop.example.test.key for shop.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

Then the origin, which logs what it is sent:

```sh runnable
sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
log_format origin '$remote_addr "$http_host" xff="$http_x_forwarded_for" '
                  'proto="$http_x_forwarded_proto" via="$http_via" '
                  'loop="$http_cdn_loop" ray="$http_cf_ray"';

server {
    listen 127.0.0.1:8093;
    server_name shop.example.test;
    access_log /var/log/nginx/origin.log origin;
    default_type text/plain;

    location / {
        return 200 "origin: $request_uri\n";
    }
}
EOF
```

- **`log_format origin '...';`** names a log format ([[logging]]). Each `$http_NAME` variable is a request header, the name lower-cased with dashes as underscores: `$http_cdn_loop` is `CDN-Loop`, `$http_cf_ray` is `Cf-Ray`. A header that is absent logs as an empty string here, inside the quotes.
- **`listen 127.0.0.1:8093;`** keeps the origin off ports 80 and 443, so the only way to it from the browser's side is the edge.
- **`access_log /var/log/nginx/origin.log origin;`** writes this server's requests to their own file in that format.

And the edge:

```sh runnable
sudo tee /etc/nginx/conf.d/edge.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    server_name shop.example.test;
    ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

    location / {
        proxy_pass http://127.0.0.1:8093;
        proxy_bind 127.0.0.20;
        proxy_set_header Host              $host;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Via               "1.1 lab-edge";
        proxy_set_header CDN-Loop          "lab-cdn";
        proxy_set_header Cf-Ray            "$request_id-LAB";
    }
}
EOF
```

- **`proxy_pass http://127.0.0.1:8093;`** fetches from the origin over plain HTTP, which is what Cloudflare calls the Flexible mode, below.
- **[`proxy_bind 127.0.0.20;`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_bind)** "Makes outgoing connections to a proxied server originate from the specified local IP address" (0.8.22). The origin sees the edge connect from 127.0.0.20, inside the CDN's range, as it would see a real POP's address.
- **`Host $host`** keeps your domain name in the request; an origin serving several sites needs it to pick the `server`. CDNs send the visitor's host by default, and let you override it per origin.
- **`X-Forwarded-For $proxy_add_x_forwarded_for`** appends the address the edge got the request from, as every CDN does ([[reverse-proxy-basics]]).
- **`X-Forwarded-Proto $scheme`**: `https` here, the scheme the visitor used. Cloudflare's docs: the header carries "the protocol (HTTP or HTTPS) that a visitor used to connect to Cloudflare", and "If the client set a different value, it will be overwritten."
- **`Via "1.1 lab-edge"`** is the standard proxy trail; Azure Front Door, for one, adds `Via: 1.1 Azure`.
- **`CDN-Loop "lab-cdn"`** is [RFC 8586](https://www.rfc-editor.org/rfc/rfc8586.html)'s loop detection: each CDN adds its name, and one that sees its own name too often refuses the request. Cloudflare sends `CDN-Loop: cloudflare`; Fastly's VCL services use `Fastly-FF` for the same purpose.
- **`Cf-Ray "$request_id-LAB"`** imitates Cloudflare's request ID: `$request_id` is 32 random hex digits nginx makes per request. Cloudflare's looks like `230b030023ae2822-SJC`, the suffix naming the data centre, and the visitor gets the same value back, so a visitor's error report can be matched to your log line. CloudFront sends `X-Amz-Cf-Id` and Azure Front Door `X-Azure-Ref` for the same job.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q origin || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/cart
origin: /cart

$ tail -n 1 /var/log/nginx/origin.log
127.0.0.20 "shop.example.test" xff="127.0.0.1" proto="https" via="1.1 lab-edge" loop="lab-cdn" ray="0d1e7f3a9b2c4d5e6f708192a3b4c5d6-LAB"
```
<!-- capture: the origin log line starts with 127.0.0.20, xff is 127.0.0.1, proto https; the ray value varies -->

The loop polls until the reload has taken effect, at most 40 times a quarter second apart, then asks once more for `/cart`. Read the log line field by field:

- `127.0.0.20`: `$remote_addr`, the edge's address. Every request through a CDN arrives from one of its addresses.
- `"shop.example.test"`: the `Host` the edge passed on.
- `xff="127.0.0.1"`: the visitor, as the edge saw it. curl ran from 127.0.0.1, which plays the visitor here.
- `proto="https"`: the visitor used HTTPS, although the edge fetched over HTTP.
- `via`, `loop` and `ray`: the trail headers above.

A real CDN sends more: Cloudflare adds `CF-Connecting-IP`, `CF-IPCountry` and `CF-Visitor`, CloudFront optional `CloudFront-Viewer-*` headers, Azure Front Door `X-Azure-ClientIP`, `X-Azure-SocketIP` and `X-Azure-FDID`. Logging the request ID and the client headers at the origin is what makes an incident traceable from the visitor to your back end.

## Flexible TLS and the redirect loop

A CDN that ends the visitor's TLS still has to choose how to talk to the origin. Cloudflare names its choices [encryption modes](https://developers.cloudflare.com/ssl/origin-configuration/ssl-modes/):

| Mode | Visitor to Cloudflare | Cloudflare to the origin |
| --- | --- | --- |
| Off | HTTP | HTTP |
| Flexible | HTTP or HTTPS | always HTTP |
| Full | HTTP or HTTPS | the visitor's protocol; HTTPS "without validating the origin's certificate" |
| Full (strict) | HTTP or HTTPS | like Full, with "validation of the origin server's certificate" (a public CA's or a Cloudflare Origin CA one) |
| Strict (SSL-Only Origin Pull) | HTTP or HTTPS | always HTTPS, validated |

Flexible is "common for origins that do not support TLS", and the docs recommend upgrading. Its trap is a configuration this course taught as good practice: an origin that redirects every HTTP request to HTTPS. Under Flexible, every request Cloudflare sends the origin is HTTP, so the origin redirects it; the visitor's browser follows to `https://`, which is Cloudflare again, which fetches over HTTP again. Cloudflare's troubleshooting page names the result, `ERR_TOO_MANY_REDIRECTS`.

The lab edge fetches over HTTP like Flexible. Give the origin the usual redirect:

```sh runnable
sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
log_format origin '$remote_addr "$http_host" xff="$http_x_forwarded_for" '
                  'proto="$http_x_forwarded_proto" via="$http_via" '
                  'loop="$http_cdn_loop" ray="$http_cf_ray"';

server {
    listen 127.0.0.1:8093;
    server_name shop.example.test;
    access_log /var/log/nginx/origin.log origin;
    default_type text/plain;

    if ($scheme = http) {
        return 301 https://$host$request_uri;
    }

    location / {
        return 200 "origin: $request_uri\n";
    }
}
EOF
```

`$scheme` is the scheme of the connection nginx accepted, and on this plain listener it is always `http`, so every request is redirected: the server-level `if` runs in the rewrite phase, before any location is chosen.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' https://shop.example.test/ | grep -q 301 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ curl -sS -m 10 -L --max-redirs 5 -o /dev/null -w '%{http_code} after %{num_redirects} redirects\n' https://shop.example.test/cart
curl: (47) Maximum (5) redirects followed
301 after 5 redirects

$ tail -n 3 /var/log/nginx/origin.log
127.0.0.20 "shop.example.test" xff="127.0.0.1" proto="https" via="1.1 lab-edge" loop="lab-cdn" ray="5b0c2e7d41f69a83c2d5e0b7f1a4c9e2-LAB"
127.0.0.20 "shop.example.test" xff="127.0.0.1" proto="https" via="1.1 lab-edge" loop="lab-cdn" ray="9e3f1a6c27b8d405e1c7a2f9b6d3e084-LAB"
127.0.0.20 "shop.example.test" xff="127.0.0.1" proto="https" via="1.1 lab-edge" loop="lab-cdn" ray="c41d8b2e9f7a0635d4b1e8c2a7f9d316-LAB"
```
<!-- capture: curl stops with error 47 and the -w line still prints 301 after 5 redirects; the origin log lines all say proto="https" -->

- **`-L`** follows redirects, as a browser does; **`--max-redirs 5`** gives up after five, where a browser gives up after about twenty.
- **`-w '%{http_code} after %{num_redirects} redirects\n'`** prints the last status and how many redirects were followed, after the error message `curl: (47) Maximum (5) redirects followed`, curl's exit code 47.
- The origin's log has a line for every round, and each says `proto="https"`: the edge told the origin, on every request, that the visitor was already on HTTPS. The origin did not listen.

There are three fixes, best first:

1. **Encrypt to the origin** (Full (strict)): give nginx a certificate the CDN validates, listen on 443, and keep the redirect on port 80 for visitors who arrive over HTTP. Cloudflare's fix for the loop is to move to "Full or higher". Other CDNs have the same switch: CloudFront's origin protocol policy (HTTP only, HTTPS only, match viewer), Azure Front Door's forwarding protocol.
2. **Redirect at the edge, not the origin**: CDNs can redirect HTTP visitors themselves (Cloudflare's "Always Use HTTPS", CloudFront's viewer protocol policy), and the origin stops redirecting.
3. **Believe the CDN's `X-Forwarded-Proto`**, but only from the CDN's addresses. A header anyone can send is a header an attacker sets: the origin would believe a direct request that says `https`, which matters wherever `$scheme` decides something, such as a `Secure` cookie or an absolute URL in a page.

The third fix shows how an origin reads a CDN header safely, the pattern of the whole module:

```sh runnable
sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
log_format origin '$remote_addr "$http_host" xff="$http_x_forwarded_for" '
                  'proto="$http_x_forwarded_proto" via="$http_via" '
                  'loop="$http_cdn_loop" ray="$http_cf_ray"';

geo $from_cdn {
    default        0;
    127.0.0.16/28  1;
}

map "$from_cdn:$http_x_forwarded_proto" $visitor_scheme {
    default    $scheme;
    "1:https"  https;
    "1:http"   http;
}

server {
    listen 127.0.0.1:8093;
    server_name shop.example.test;
    access_log /var/log/nginx/origin.log origin;
    default_type text/plain;

    if ($visitor_scheme = http) {
        return 301 https://$host$request_uri;
    }

    location / {
        return 200 "origin: $request_uri via $visitor_scheme\n";
    }
}
EOF
```

- **[`geo $from_cdn { ... }`](https://nginx.org/en/docs/http/ngx_http_geo_module.html)** sets a variable by the client address, `$remote_addr` unless another variable is named: `1` for the CDN's range, `0` for everyone else. `geo` takes CIDR networks and lives in `http`, so it sits outside the `server` ([[variables-and-maps]]).
- **`map "$from_cdn:$http_x_forwarded_proto" $visitor_scheme`** joins the two into one string, `1:https` for a CDN request that says HTTPS, and maps it. Only the two strings starting with `1:` believe the header; `default $scheme` covers every other case, including a header from outside the range (`0:https`) and a CDN request with no header (`1:`).
- **`if ($visitor_scheme = http)`** redirects only visitors who really came over HTTP.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 https://shop.example.test/ 2>/dev/null | grep -q origin || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 https://shop.example.test/cart
origin: /cart via https

$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: shop.example.test' -H 'X-Forwarded-Proto: https' http://127.0.0.1:8093/cart
301 https://shop.example.test/cart

$ curl -sS -m 10 --interface 127.0.0.21 -H 'Host: shop.example.test' -H 'X-Forwarded-Proto: https' http://127.0.0.1:8093/cart
origin: /cart via https
```
<!-- capture: through the edge 200 with "via https"; the direct request from 127.0.0.1 claiming https gets 301; the request from 127.0.0.21 is believed -->

- Through the edge the page loads: the edge connected from 127.0.0.20 and said `https`.
- A direct request from 127.0.0.1 that claims `https` is redirected anyway: its address is outside the range, so the header is ignored. `%{redirect_url}` is where the redirect points.
- **`--interface 127.0.0.21`** makes curl's connection come from 127.0.0.21, another CDN address, and the claim is believed.

The same pattern, a fact taken from a header only when the connection comes from the CDN, is how the third lesson reads the visitor's address, with the realip module doing the address part.

```mistakes
- **Flexible mode with an origin that redirects to HTTPS.** Every request loops. Encrypt to the origin (Full (strict)), or redirect at the edge and not at the origin.
- **Trusting `X-Forwarded-Proto` from anyone.** A direct request then decides your scheme. Take it only from the CDN's addresses, as the `geo` and `map` above do.
- **Taking the CDN's word for anything on a connection from outside its ranges.** Every CDN header can be typed by hand; only the connection's address tells you who sent it.
- **Reading the origin's access log as visitors.** `$remote_addr` is the CDN's address on every line until you configure realip.
```

## Practice

```quiz
id: cd-tiers
question: "Why do CDNs offer a tier between their POPs and the origin (Cloudflare's Tiered Cache, CloudFront's Origin Shield, Fastly's shielding)?"
options:
  - "To give each visitor a second copy of the TLS session"
  - text: "So that a miss in hundreds of POPs reaches the origin from only a few places, which collapses repeated misses and cuts origin connections"
    correct: true
  - "To keep the visitor's address in the TCP connection to the origin"
  - "Because POPs cannot store anything themselves"
explain: "Lower tiers ask an upper tier, and only the upper tier fetches from the origin."
```

```quiz
id: cd-pingora
question: "Which reasons did Cloudflare give for replacing nginx with Pingora?"
options:
  - text: "Each request is served by one worker, which balanced load badly across cores"
    correct: true
  - text: "Connection pools to origins are per worker, so more workers meant worse connection reuse"
    correct: true
  - text: "nginx is written in C, which is not memory safe, and Cloudflare's code around it was hard to keep safe"
    correct: true
  - "nginx cannot proxy HTTPS to origins"
  - "nginx has no cache"
explain: "All three are in the 2022 Pingora post; the last two options are simply false."
```

```quiz
id: cd-fastly
question: "What did Fastly's configuration language VCL evolve from?"
options:
  - "OpenResty's Lua"
  - text: "The Varnish proxy cache's configuration language"
    correct: true
  - "nginx's configuration language"
  - "WebAssembly"
explain: "Fastly's docs: VCL 'evolved from the Varnish proxy cache'. Its separate Compute platform runs WebAssembly."
```

```quiz
id: cd-loop
question: "An origin redirects every HTTP request to HTTPS, and its CDN is set to fetch over plain HTTP whatever the visitor used. What happens?"
options:
  - "The CDN follows the redirect itself and caches the HTTPS page"
  - text: "Every request is redirected forever: the visitor follows to HTTPS at the CDN, which fetches over HTTP again"
    correct: true
  - "Only the first request is redirected"
  - "The CDN rejects the origin's certificate"
explain: "That is Cloudflare's Flexible mode plus an origin redirect, and the cure is Full (strict) or redirecting at the edge."
```

```quiz
id: cd-cdnloop
question: "What is the `CDN-Loop` request header (RFC 8586) for?"
options:
  - "It tells the origin which POP to send the response to"
  - text: "Each CDN adds its name, so a CDN that sees its own name again can stop a request that loops through it"
    correct: true
  - "It carries the visitor's address"
  - "It asks the origin not to cache the response"
explain: "Cloudflare sends `CDN-Loop: cloudflare`."
```

```quiz
id: cd-proto
question: "Why does the origin above check the address before believing `X-Forwarded-Proto: https`?"
options:
  - "Because nginx cannot read `X-Forwarded-Proto` otherwise"
  - text: "Because anyone can send the header; only a connection from the CDN's range makes it the CDN's statement"
    correct: true
  - "Because `map` needs two inputs"
  - "Because the CDN sends the header only over IPv6"
explain: "A direct request claiming HTTPS would otherwise decide your scheme."
```

```task
id: cd-fix-loop
title: Stop the redirect loop
goal: |
  The setup builds the lab of this lesson: an edge for `https://shop.example.test` on 443 that fetches over plain HTTP from 127.0.0.20, and an origin on `127.0.0.1:8093` that redirects every request to HTTPS, so every page loops. The CDN's range is 127.0.0.16/28. Change only `/etc/nginx/conf.d/origin.conf` so that:
  - pages load through the edge (`https://shop.example.test/cart` answers 200);
  - the origin still redirects a request that came over HTTP, which a CDN address says with `X-Forwarded-Proto: http`;
  - a direct request from outside the range is redirected even when it sends `X-Forwarded-Proto: https`.
  Reload.
setup: |
  nlab cert shop.example.test > /dev/null
  sudo tee /etc/nginx/conf.d/edge.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name shop.example.test;
      ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

      location / {
          proxy_pass http://127.0.0.1:8093;
          proxy_bind 127.0.0.20;
          proxy_set_header Host              $host;
          proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
      }
  }
  EOF
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.1:8093;
      server_name shop.example.test;
      default_type text/plain;

      if ($scheme = http) {
          return 301 https://$host$request_uri;
      }

      location / {
          return 200 "origin: $request_uri\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "A `geo` block on the connection's address tells the CDN from everyone else."
  - "A `map` on `\"$from_cdn:$http_x_forwarded_proto\"` can give `https` only for `1:https`, and `$scheme` by default."
  - "`geo` and `map` go outside the `server` block, in the same file."
checks:
  - name: pages load through the edge
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://shop.example.test/cart 2>&1
    expect: "200"
    within: 30
  - name: a CDN request for an HTTP visitor is redirected
    run: |
      curl -sS -m 10 --interface 127.0.0.21 -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: shop.example.test' -H 'X-Forwarded-Proto: http' http://127.0.0.1:8093/cart 2>&1
    expect: "301 https://shop.example.test/cart"
  - name: a direct request claiming https is still redirected
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: shop.example.test' -H 'X-Forwarded-Proto: https' http://127.0.0.1:8093/cart 2>&1
    expect: "301 https://shop.example.test/cart"
solution: |
  sudo tee /etc/nginx/conf.d/origin.conf > /dev/null <<'EOF'
  geo $from_cdn {
      default        0;
      127.0.0.16/28  1;
  }

  map "$from_cdn:$http_x_forwarded_proto" $visitor_scheme {
      default    $scheme;
      "1:https"  https;
      "1:http"   http;
  }

  server {
      listen 127.0.0.1:8093;
      server_name shop.example.test;
      default_type text/plain;

      if ($visitor_scheme = http) {
          return 301 https://$host$request_uri;
      }

      location / {
          return 200 "origin: $request_uri\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
