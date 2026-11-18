---
id: locking-the-origin
title: "Locking the origin"
summary: "A CDN protects only the traffic that goes through it, and an origin anyone can reach directly is the way around its firewall, its rate limits and its cache. Lock nginx down in layers: the CDN's address ranges, checked on the connection's address because realip has already replaced $remote_addr (allow and deny after realip refuse every visitor); a secret header the CDN adds, checked with map, rotated with two keys and stripped before the application; and client certificates like Cloudflare's authenticated origin pulls, with the certificate's subject checked because a provider's shared certificate proves only the provider. Then see the designs with no public origin at all: Cloudflare Tunnel, CloudFront VPC origins, Front Door Private Link and Akamai Site Shield."
minutes: 40
objectives:
  - "Explain why an origin must refuse direct traffic, how origins are found, and why a CDN's shared address ranges prove the CDN but not your account"
  - "See allow and deny after realip refuse every visitor, and lock on the connection's address with geo $realip_remote_addr instead"
  - "Require a secret request header with map, rotate it with two accepted values, and strip it before the application"
  - "Require a client certificate from the CDN as authenticated origin pulls do, and check its subject with map"
  - "Describe Cloudflare Tunnel, CloudFront VPC origins, Azure Front Door Private Link and Akamai Site Shield, and what each removes"
sources:
  - title: "Cloudflare: Protect your origin server"
    url: https://developers.cloudflare.com/fundamentals/security/protect-your-origin-server/
  - title: "Cloudflare: Authenticated Origin Pulls"
    url: https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/
  - title: "Cloudflare: Authenticated Origin Pulls, zone-level setup"
    url: https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/set-up/zone-level/
  - title: "Cloudflare: Cloudflare Tunnel"
    url: https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/
  - title: "AWS: Restrict access to Application Load Balancers (custom header, prefix list)"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/restrict-access-to-load-balancer.html
  - title: "AWS: Add custom headers to origin requests"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/add-origin-custom-headers.html
  - title: "AWS: Restrict access with VPC origins"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-vpc-origins.html
  - title: "Microsoft: Secure traffic to Azure Front Door origins"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/origin-security
  - title: "Akamai: Site Shield"
    url: https://techdocs.akamai.com/site-shield/docs/welcome-site-shield
  - title: "nginx: Module ngx_http_geo_module"
    url: https://nginx.org/en/docs/http/ngx_http_geo_module.html
  - title: "nginx: Module ngx_http_access_module"
    url: https://nginx.org/en/docs/http/ngx_http_access_module.html
  - title: "nginx: $realip_remote_addr"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html#variables
  - title: "nginx: ssl_verify_client"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_verify_client
---

## The way around the CDN

Everything a CDN does for security, absorbing floods, the WAF, rate limits, bot rules, happens at its edge. A request that goes straight to your origin's address skips all of it, and skips the cache too, so a modest flood aimed at the origin does what a large one at the CDN cannot. The CDN hides the origin's address, but not well: Cloudflare's guide to protecting an origin starts with the ways it leaks, DNS records that are not proxied ("SPF, TXT, and more"), a mail server on the same machine whose bounces "reveal the mail server IP", and history: "DNS records are in the public domain. Historical records are kept", so it advises to "rotate your origin IPs" after moving behind the CDN.

So the origin must refuse anything that did not come through the CDN, and there are layers to that, from weakest to strongest:

| Lock | What it proves | Providers' view |
| --- | --- | --- |
| The CDN's address ranges, in a firewall or in nginx | The connection comes from that CDN | Cloudflare: "Moderately secure", "Vulnerable to IP spoofing". Azure: "IP address filtering alone isn't sufficient ... because other Azure customers use the same IP addresses." Akamai: Site Shield is "not a substitute for authentication". |
| A secret header the CDN adds | The request went through your CDN configuration | Cloudflare: "Moderately secure". CloudFront's guide: it "relies on keeping the custom header name and value secret". Front Door: check `X-Azure-FDID`. |
| A client certificate (mutual TLS) | The TLS client holds the CDN's key; with your own certificate, your zone | Cloudflare's authenticated origin pulls: "Very secure", and its shared certificate "only guarantees that a request is coming from the Cloudflare network". |
| No public address at all | Nothing can reach the origin but the provider's connector | Cloudflare Tunnel: "Very secure". CloudFront VPC origins, Front Door Private Link. |

The ranges are shared: every customer of a CDN sends from the same addresses. Anyone can open an account, point their own site at your origin's address, and send requests through the CDN that your range check accepts. Ranges stop the internet at large; the header or the certificate stops the CDN's other customers. Use at least two layers.

## Ranges after realip: the trap

The natural lock is the access module: `allow` the CDN's ranges, `deny all`. Behind a CDN the origin also uses realip, and the two together fail. The lab's CDN range is 127.0.0.16/28 again:

```sh runnable
sudo tee /etc/nginx/conf.d/lock.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   CF-Connecting-IP;

    default_type text/plain;

    location / {
        allow 127.0.0.16/28;
        deny  all;
        try_files /nothing-here @hello;
    }

    location @hello {
        return 200 "hello $remote_addr\n";
    }
}
EOF
```

- **`allow 127.0.0.16/28; deny all;`** in the location: the [access module](https://nginx.org/en/docs/http/ngx_http_access_module.html) checks the rules in order and answers 403 when `deny` matches.
- **`try_files /nothing-here @hello;`** passes the request to the named location, because a `return` here would answer before `allow` and `deny` ran: `return` belongs to the rewrite phase and access checks come after it ([[access-control-and-auth]]). No file called `nothing-here` exists, so the request goes to `@hello`.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>/dev/null | grep -q 403 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w 'through the CDN: %{http_code}\n' --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/; curl -sS -m 10 -o /dev/null -w 'direct: %{http_code}\n' http://shop.example.test/; tail -n 2 /var/log/nginx/error.log
through the CDN: 403
direct: 403
2026/11/18 10:31:07 [error] 2214#2214: *41 access forbidden by rule, client: 203.0.113.7, server: shop.example.test, request: "GET / HTTP/1.1", host: "shop.example.test"
2026/11/18 10:31:07 [error] 2214#2214: *42 access forbidden by rule, client: 127.0.0.1, server: shop.example.test, request: "GET / HTTP/1.1", host: "shop.example.test"
```
<!-- capture: 403 both times; the first error line names client 203.0.113.7 -->

The direct request is refused, as intended, and so is every real visitor. The error log says why: `client: 203.0.113.7`. realip ran first, in the earliest phase, and replaced the connection's address with the visitor's; the access module then checked the visitor against the CDN's range. Every module after realip sees the visitor, which is what you want for logs and rate limits and exactly what you do not want here.

The fix checks the address the connection really came from, which realip keeps in `$realip_remote_addr`. `allow` and `deny` cannot be given a variable, but `geo` can:

```sh runnable
sudo tee /etc/nginx/conf.d/lock.conf > /dev/null <<'EOF'
geo $realip_remote_addr $from_cdn {
    default        0;
    127.0.0.16/28  1;
}

server {
    listen 80;
    server_name shop.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   CF-Connecting-IP;

    default_type text/plain;

    if ($from_cdn = 0) {
        return 403;
    }

    location / {
        return 200 "hello $remote_addr\n";
    }
}
EOF
```

- **`geo $realip_remote_addr $from_cdn { ... }`**: the first argument is the address `geo` looks up. Without it `geo` uses the client address, which after realip is the visitor's, the same trap. [`$realip_remote_addr`](https://nginx.org/en/docs/http/ngx_http_realip_module.html#variables) is the connection's address whether realip changed `$remote_addr` or not. In production the range lines come from the include file the previous lesson's script writes.
- **`if ($from_cdn = 0) { return 403; }`** at server level runs in the server's rewrite phase, after realip and before any location is chosen, so it covers every location in the server. Here a `return` is the lock itself, not an answer that skips one, so it is safe; the location can now answer with `return` too, since there is no `allow` or `deny` left to skip.
- **`return 444;`** instead of 403 closes the connection without any answer, which tells a scanner less.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 --interface 127.0.0.20 http://shop.example.test/ 2>/dev/null | grep -q hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/; curl -sS -m 10 -o /dev/null -w 'direct: %{http_code}\n' -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/
hello 203.0.113.7
direct: 403
```
<!-- capture: hello for the visitor through the CDN, 403 direct -->

The same lock belongs a layer lower too: a firewall (nftables, a cloud security group, AWS's managed prefix list `com.amazonaws.global.cloudfront.origin-facing`, Azure's `AzureFrontDoor.Backend` service tag) that drops other connections before they reach nginx at all. nginx's check is the second line, and the one that still holds when someone opens the firewall.

## A secret header

The CDN can add a request header on its way to the origin: CloudFront's origin custom headers, a Cloudflare Transform Rule, Fastly VCL, Front Door's own `X-Azure-FDID`. A value only you and the CDN know proves that the request went through your configuration on the CDN, which the ranges cannot. A `map` checks it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/lock.conf > /dev/null <<'EOF'
geo $realip_remote_addr $from_cdn {
    default        0;
    127.0.0.16/28  1;
}

map $http_x_origin_verify $origin_key {
    default       0;
    "lab-7f3a9c"  1;
}

map "$from_cdn$origin_key" $origin_ok {
    default  0;
    "11"     1;
}

server {
    listen 80;
    server_name shop.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   CF-Connecting-IP;

    if ($origin_ok = 0) {
        return 403;
    }

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host            $host;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Origin-Verify "";
    }
}
EOF
```

- **`map $http_x_origin_verify $origin_key`**: `1` when the `X-Origin-Verify` request header has the secret value, `0` otherwise, including when it is missing.
- **`map "$from_cdn$origin_key" $origin_ok`**: the two flags side by side, `11` only when the connection is from the CDN's range and the header is right. One `if` then tests both, which avoids nesting `if` blocks, which nginx does not allow.
- **`proxy_set_header X-Origin-Verify "";`** removes the header from the request to the application: a header set to an empty string is not sent. The secret stays between the CDN and nginx, not in the application's logs or error pages. Keep it out of nginx's own `log_format` for the same reason.
- **`proxy_set_header X-Forwarded-For $remote_addr;`** passes the visitor, as realip found it, to the application as a single address.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 --interface 127.0.0.20 -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ | jq -c '{app, xff: .headers["X-Forwarded-For"]}'; curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ | grep -ci 'x-origin-verify'; curl -sS -m 10 -o /dev/null -w 'CDN without the header: %{http_code}\n' --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/; curl -sS -m 10 -o /dev/null -w 'direct with the header: %{http_code}\n' -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/
{"app":"app1","xff":"203.0.113.7"}
0
CDN without the header: 403
direct with the header: 403
```
<!-- capture: app1 sees xff 203.0.113.7, the secret appears 0 times in what the application received, then two 403s -->

- **The CDN with the header**: app1 answers, and its echo of the request headers shows the visitor in `X-Forwarded-For`.
- **`grep -ci 'x-origin-verify'`** counts the lines of app1's echo that mention the header, case-insensitively: 0, it never arrived.
- **Another customer of the same CDN**, from the range but without your secret: 403.
- **Someone who learned the secret** but connects directly: 403, the range still holds.

**Rotating the secret** without an outage takes the two-key overlap CloudFront's guide describes: accept both values, switch the CDN to the new one, then drop the old.

```nginx
map $http_x_origin_verify $origin_key {
    default       0;
    "lab-7f3a9c"  1;    # current: remove once the CDN sends the new value everywhere
    "lab-2b8e41"  1;    # next
}
```

The header is only as secret as the connection is private: over plain HTTP anyone on the path can read it, which is why CloudFront's guide pairs it with HTTPS to the origin. Behind Azure Front Door the same `map` checks `X-Azure-FDID` against your profile's ID (`a0a0a0a0-bbbb-cccc-dddd-e1e1e1e1e1e1` in Microsoft's example): Microsoft tells origins to "reject requests where the value doesn't match your Front Door profile's identifier". That ID is not a secret, but other Front Door customers cannot make Front Door send yours.

## Client certificates: authenticated origin pulls

The strongest check the CDN can make on a connection that crosses the internet is TLS client authentication: the CDN presents a certificate when it connects to the origin, and nginx refuses connections without a valid one, as [[mutual-tls-and-upstream-tls]] taught. Cloudflare calls it Authenticated Origin Pulls (AOP) and has "three independent configuration levels": **global**, with "a Cloudflare-provided certificate that is shared across all Cloudflare accounts"; **zone-level**, with a certificate you upload, "exclusive to your account"; and **per-hostname**, your certificate for chosen names. All of them need the Full or Full (strict) encryption mode, since the edge must speak TLS to the origin.

The weakness of the global certificate is the weakness of shared ranges: Cloudflare says it "only proves a request came from the Cloudflare network", not from your account. So either upload your own certificate, or check who the certificate names, or both. In the lab, the CDN's client certificate is `CN=cdn`, and another customer's, signed by the same CA, is `CN=ada`:

```console runnable
$ nlab cert shop.example.test; nlab client-cert cdn; nlab client-cert ada
/home/learner/lab/certs/shop.example.test.crt and shop.example.test.key for shop.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-cdn.crt and client-cdn.key for CN=cdn, signed by the lab CA /etc/nlab/ca/ca.crt
/home/learner/lab/certs/client-ada.crt and client-ada.key for CN=ada, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/aop.conf > /dev/null <<'EOF'
map $ssl_client_s_dn $our_cdn {
    default   0;
    "CN=cdn"  1;
}

server {
    listen 443 ssl;
    server_name shop.example.test;
    ssl_certificate     /home/learner/lab/certs/shop.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/shop.example.test.key;

    ssl_trusted_certificate /etc/nlab/ca/ca.crt;
    ssl_verify_client       on;

    default_type text/plain;

    if ($our_cdn = 0) {
        return 403;
    }

    location / {
        return 200 "hello $ssl_client_s_dn\n";
    }
}
EOF
```

- **`ssl_trusted_certificate /etc/nlab/ca/ca.crt;`** names the CA that client certificates must chain to; with Cloudflare it would be Cloudflare's origin-pull CA, or the CA of your own certificate.
- **`ssl_verify_client on;`** refuses requests without a valid client certificate with 400.
- **`map $ssl_client_s_dn $our_cdn`**: `$ssl_client_s_dn` is the certificate's subject, `CN=cdn` in RFC 2253 form. Only your CDN's certificate passes.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null https://shop.example.test/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w 'no certificate: %{http_code}\n' https://shop.example.test/; curl -sS -m 10 -o /dev/null -w 'another customer: %{http_code}\n' --cert ~/lab/certs/client-ada.crt --key ~/lab/certs/client-ada.key https://shop.example.test/; curl -sS -m 10 --cert ~/lab/certs/client-cdn.crt --key ~/lab/certs/client-cdn.key https://shop.example.test/
no certificate: 400
another customer: 403
hello CN=cdn
```
<!-- capture: 400, 403, then hello CN=cdn -->

- **No certificate**: 400, "No required SSL certificate was sent", the page [[mutual-tls-and-upstream-tls]] showed.
- **`CN=ada`**: a valid certificate from the same CA, refused by the subject check with 403. This is the "Cloudflare network but not your zone" case.
- **`CN=cdn`**: your CDN.

Combine it with the range check for the same reasons as before; the certificate is the layer that does not depend on keeping a string secret.

## No public origin at all

The strongest lock is an origin with no address to connect to:

- **Cloudflare Tunnel.** A daemon, `cloudflared`, runs next to nginx and makes "outbound-only connections to Cloudflare's global network"; Cloudflare sends requests down those connections. nginx listens on 127.0.0.1 only, the firewall allows nothing inbound, and there is nothing to scan. Authenticated origin pulls do not apply, since nothing connects in. nginx's job is unchanged, except that every connection now comes from `cloudflared` on the same machine, so realip trusts 127.0.0.1 for `CF-Connecting-IP`.
- **CloudFront VPC origins.** CloudFront connects to an ALB, an NLB or EC2 instances in private subnets of your VPC, which have no public address.
- **Azure Front Door Private Link** (Premium tier): Front Door reaches the origin over a private endpoint, and Microsoft tells you to "disallow traffic that doesn't come through Private Link".
- **Akamai Site Shield** sits between: a small, defined set of Akamai addresses (a "map") that alone fetches from your origin, so the firewall allowlist is short; Akamai still adds that it is "not a substitute for authentication".
- **Cloudflare Dedicated CDN Egress IPs** (Enterprise) are the same idea: addresses "reserved exclusively for your account", so the range check stops other customers too.

```mistakes
- **`allow` and `deny` with the CDN's ranges, after realip.** They check the visitor, so every visitor gets 403. Check `$realip_remote_addr` with `geo`, or lock in the firewall.
- **`geo $from_cdn { ... }` without `$realip_remote_addr`.** `geo` then reads the visitor's address too.
- **`allow` and `deny` beside a `return` in one location.** The `return` answers first and the lock never runs. Lock at server level, or answer from a named location.
- **Ranges as the only lock.** Every customer of the CDN sends from them. Add a secret header or a client certificate.
- **Passing the secret header to the application.** It ends up in its logs. `proxy_set_header X-Origin-Verify "";` drops it.
- **Trusting a provider's shared client certificate alone.** It proves the provider, not your account. Check the subject, or use your own certificate.
```

## Practice

```quiz
id: lo-shared
question: "Why is an allowlist of the CDN's address ranges not enough on its own?"
options:
  - "Because the ranges change every minute"
  - text: "Because every customer of the CDN sends from the same ranges, so anyone with an account can reach your origin through it"
    correct: true
  - "Because the CDN connects over IPv6 only"
  - "Because nginx cannot match CIDR ranges"
explain: "Azure: 'other Azure customers use the same IP addresses'. Add a header or certificate check."
```

```quiz
id: lo-trap
question: "With realip trusting the CDN for CF-Connecting-IP, `allow 127.0.0.16/28; deny all;` answers 403 to visitors coming through the CDN. Why?"
options:
  - "allow and deny run before realip"
  - text: "realip has already replaced the address with the visitor's, so allow and deny check the visitor, who is not in the CDN's range"
    correct: true
  - "The CDN's header is too long"
  - "deny all always wins over allow"
explain: "Check the connection's address, $realip_remote_addr, with geo."
```

```quiz
id: lo-geo
question: "Which line looks up the address the connection actually came from, after realip has run?"
options:
  - "`geo $from_cdn { ... }`"
  - text: "`geo $realip_remote_addr $from_cdn { ... }`"
    correct: true
  - "`geo $remote_addr $from_cdn { ... }`"
  - "`map $remote_addr $from_cdn { ... }`"
explain: "Without a variable, geo uses the client address, which realip has changed."
```

```quiz
id: lo-strip
question: "What does `proxy_set_header X-Origin-Verify \"\";` do?"
options:
  - "Sends the header with an empty value"
  - text: "Removes the header from the request to the back end, so the secret never reaches the application"
    correct: true
  - "Rejects requests without the header"
  - "Logs the header"
explain: "A header set to an empty string is not passed."
```

```quiz
id: lo-rotate
question: "How do you rotate the secret header without refusing traffic?"
options:
  - "Change the value in nginx and the CDN at the same moment"
  - text: "Accept both values in the map, switch the CDN to the new one, then remove the old value"
    correct: true
  - "Remove the check for a day"
  - "Use a regex that accepts any value starting with lab-"
explain: "That is the overlap CloudFront's guide describes for its custom header."
```

```quiz
id: lo-aop
question: "A Cloudflare zone uses global authenticated origin pulls, with Cloudflare's shared certificate. What does a valid client certificate prove?"
options:
  - "That the request is for your zone"
  - text: "Only that the request comes from the Cloudflare network"
    correct: true
  - "That the visitor logged in"
  - "Nothing; it is not verified"
explain: "Cloudflare's own words about the global certificate. Upload your own (zone-level or per hostname), or check the subject, to tie it to your account."
```

```quiz
id: lo-tunnel
question: "Why do authenticated origin pulls not apply to an origin behind Cloudflare Tunnel?"
options:
  - "Because Tunnel needs HTTP/1.0"
  - text: "Because cloudflared makes outbound connections to Cloudflare, so nothing connects in to the origin to present a certificate"
    correct: true
  - "Because Tunnel encrypts nothing"
  - "Because Tunnel works only with Apache"
explain: "With no inbound listener, the firewall can refuse everything."
```

```task
id: origin-lock
title: Lock the origin to your CDN
goal: |
  The setup writes `/etc/nginx/conf.d/lock.conf`: `shop.example.test` on port 80 takes the visitor from `CF-Connecting-IP` on connections from the CDN's range 127.0.0.16/28, and a location with `allow 127.0.0.16/28; deny all;` passes to `@hello`, which answers `hello $remote_addr`. Right now every visitor gets 403. Rewrite the file so that:
  - a request from the CDN's range with `X-Origin-Verify: lab-7f3a9c` answers `hello` and the visitor's address;
  - a request from the range without that header, or with another value, gets 403;
  - a request from anywhere else gets 403, with or without the header.
  Reload.
setup: |
  sudo tee /etc/nginx/conf.d/lock.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      set_real_ip_from 127.0.0.16/28;
      real_ip_header   CF-Connecting-IP;

      default_type text/plain;

      location / {
          allow 127.0.0.16/28;
          deny  all;
          try_files /nothing-here @hello;
      }

      location @hello {
          return 200 "hello $remote_addr\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "After realip, `allow` and `deny` see the visitor. `geo $realip_remote_addr $from_cdn { ... }` sees the connection."
  - "A `map` on `$http_x_origin_verify` gives 1 for the secret, and a second `map` on `\"$from_cdn$origin_key\"` gives 1 only for `11`."
  - "One server-level `if ($origin_ok = 0) { return 403; }` locks every location."
checks:
  - name: the CDN with the secret reaches the site
    run: |
      curl -sS -m 10 --interface 127.0.0.21 -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ 2>&1
    expect: "hello 203.0.113.7"
    within: 30
  - name: the CDN without the secret gets 403
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.21 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/ 2>&1
    expect: "403"
  - name: the CDN with a wrong secret gets 403
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.21 -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Origin-Verify: lab-0000' http://shop.example.test/ 2>&1
    expect: "403"
  - name: a direct request with the secret gets 403
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ 2>&1
    expect: "403"
  - name: another outside address with the secret gets 403
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.66 -H 'X-Origin-Verify: lab-7f3a9c' http://shop.example.test/ 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/lock.conf > /dev/null <<'EOF'
  geo $realip_remote_addr $from_cdn {
      default        0;
      127.0.0.16/28  1;
  }

  map $http_x_origin_verify $origin_key {
      default       0;
      "lab-7f3a9c"  1;
  }

  map "$from_cdn$origin_key" $origin_ok {
      default  0;
      "11"     1;
  }

  server {
      listen 80;
      server_name shop.example.test;

      set_real_ip_from 127.0.0.16/28;
      real_ip_header   CF-Connecting-IP;

      default_type text/plain;

      if ($origin_ok = 0) {
          return 403;
      }

      location / {
          return 200 "hello $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
