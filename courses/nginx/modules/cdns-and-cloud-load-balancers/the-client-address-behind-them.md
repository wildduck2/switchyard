---
id: the-client-address-behind-them
title: "The client address behind them"
summary: "Behind a CDN or a cloud load balancer every connection comes from the provider, and each provider tells you the visitor in its own way: CF-Connecting-IP, Fastly-Client-IP, True-Client-IP, CloudFront-Viewer-Address with a port, X-Azure-ClientIP, or an X-Forwarded-For whose last entry is the load balancer itself on Google Cloud. Learn who may set each header, configure realip to trust it only from the provider's ranges, read an address and port from one header, walk Google's chain with real_ip_recursive, see why realip cannot read the standard Forwarded header, and keep the ranges current with a script that tests before it reloads."
minutes: 35
objectives:
  - "Name the header each CDN and cloud load balancer uses for the visitor's address, and which of them a client can set itself"
  - "Configure realip to take CF-Connecting-IP only from the CDN's ranges, and show that the same header from anywhere else changes nothing"
  - "Take an address and a port from CloudFront-Viewer-Address into $remote_addr and $remote_port"
  - "Find the visitor in Google Cloud's X-Forwarded-For, whose last entry is the load balancer's own address, with set_real_ip_from and real_ip_recursive"
  - "Explain why realip cannot use RFC 7239's Forwarded header, and keep provider ranges current with a script that runs nginx -t before reloading"
sources:
  - title: "nginx: Module ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "nginx source: ngx_http_realip_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_realip_module.c
  - title: "Cloudflare: HTTP headers"
    url: https://developers.cloudflare.com/fundamentals/reference/http-headers/
  - title: "Cloudflare: Restoring original visitor IPs"
    url: https://developers.cloudflare.com/support/troubleshooting/restoring-visitor-ips/restoring-original-visitor-ips/
  - title: "Cloudflare: IP ranges"
    url: https://www.cloudflare.com/ips/
  - title: "Fastly: Fastly-Client-IP"
    url: https://www.fastly.com/documentation/reference/http/http-headers/Fastly-Client-IP/
  - title: "Fastly: X-Forwarded-For"
    url: https://www.fastly.com/documentation/reference/http/http-headers/X-Forwarded-For/
  - title: "Fastly: Public IP list API"
    url: https://www.fastly.com/documentation/reference/api/utils/public-ip-list/
  - title: "Akamai: Origin Server behavior (True Client IP Header)"
    url: https://techdocs.akamai.com/property-mgr/docs/origin-server
  - title: "AWS: Add CloudFront request headers"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/adding-cloudfront-headers.html
  - title: "AWS: Request and response behavior for custom origins"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/RequestAndResponseBehaviorCustomOrigin.html
  - title: "AWS: AWS IP address ranges"
    url: https://docs.aws.amazon.com/vpc/latest/userguide/aws-ip-ranges.html
  - title: "AWS: X-Forwarded headers for Application Load Balancers"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/x-forwarded-headers.html
  - title: "Google Cloud: External Application Load Balancer overview (X-Forwarded-For)"
    url: https://cloud.google.com/load-balancing/docs/https
  - title: "Microsoft: Azure Front Door HTTP headers"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/front-door-http-headers-protocol
  - title: "Microsoft: Application Gateway FAQ (X-Forwarded-For)"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/application-gateway-faq
  - title: "RFC 7239: Forwarded HTTP Extension"
    url: https://www.rfc-editor.org/rfc/rfc7239.html
---

## Who tells you the visitor

[[reverse-proxy-basics]] taught the realip module: `set_real_ip_from` names the addresses you trust, `real_ip_header` names the header they put the client in, `real_ip_recursive` walks a chain, and `$realip_remote_addr` keeps the address the connection really came from. Behind a provider the module is the same; what changes is which header, which ranges, and who else can write that header.

| Provider | Header with the visitor | Can the visitor set it? |
| --- | --- | --- |
| **Cloudflare** | `CF-Connecting-IP`: one address. Also `X-Forwarded-For`, and `True-Client-IP` on the Enterprise plan ("no difference ... besides the name"). | No, Cloudflare writes it. |
| **Fastly** | `Fastly-Client-IP`, set "to the current value of client.ip" when the request has none. | Yes: "if a client sets this header themselves, we will use it", unless your VCL sets it in `vcl_recv`. |
| **Akamai** | `True-Client-IP` (or a name you choose) when "Send True Client IP Header" is on. | Only if "Allow Clients To Set True Client IP Header" is on. |
| **AWS CloudFront** | `X-Forwarded-For`, appended; `CloudFront-Viewer-Address` (`IP:port`) if an origin request policy adds it. | The `X-Forwarded-For` entries before CloudFront's are the client's own. |
| **AWS ALB** | `X-Forwarded-For`, appended by default (`append`; also `preserve` and `remove` modes), optionally with the client's port. | Earlier entries, yes. |
| **Google Cloud Load Balancing** (external Application Load Balancer) | `X-Forwarded-For` ending in `CLIENT_IP,LOAD_BALANCER_IP`. | Earlier entries, yes: "The load balancer does not verify any IP addresses that precede CLIENT_IP,LOAD_BALANCER_IP". |
| **Azure Front Door** | `X-Azure-SocketIP`, the address of the connection to Front Door; `X-Azure-ClientIP`; `X-Forwarded-For`, with the socket address appended. | `X-Azure-ClientIP` can differ from the socket address "because the client IP can be arbitrarily overwritten by a user"; `X-Azure-SocketIP` cannot. |
| **Azure Application Gateway** | `X-Forwarded-For` as a list of `IP:port`. | Earlier entries, yes. |
| **AWS NLB**, **Azure Load Balancer** | No HTTP headers: the address itself, or the PROXY protocol on NLB. | The lesson on cloud load balancers. |

The rule for all of them: a header is only the provider's word when the connection comes from the provider's addresses, and some providers pass a visitor's own header through. Fastly's docs give the fix for theirs, in VCL: `set req.http.Fastly-Client-IP = client.ip;` in `vcl_recv`. Fastly also modifies `X-Forwarded-For` "only on secure connections": for a visitor on plain HTTP it adds nothing, so an origin behind Fastly reads `Fastly-Client-IP` rather than that header.

## One header from the CDN's ranges

As in the first lesson, the CDN's range in this module is 127.0.0.16/28, and anything else is the internet. A server for `shop.example.test` that takes the visitor from `CF-Connecting-IP`:

```sh runnable
sudo tee /etc/nginx/conf.d/cf.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   CF-Connecting-IP;

    default_type text/plain;
    location / {
        return 200 "client $remote_addr, connection from $realip_remote_addr\n";
    }
}
EOF
```

- **`set_real_ip_from 127.0.0.16/28;`** trusts only the CDN's range. In production this is one line per published range, kept in an include file (the script at the end of this lesson writes it).
- **`real_ip_header CF-Connecting-IP;`** takes the address from that header: any header name works, and nginx reads its value as an address list, as for `X-Forwarded-For`. Cloudflare's own guide for nginx uses these two directives.
- The answer prints `$remote_addr` after realip and `$realip_remote_addr`, the connection's address.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/ 2>/dev/null | grep -q '^client 203' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/; curl -sS -m 10 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/; curl -sS -m 10 --interface 127.0.0.20 http://shop.example.test/; curl -sS -m 10 --interface 127.0.0.20 -H 'CF-Connecting-IP: 2001:db8::7' http://shop.example.test/
client 203.0.113.7, connection from 127.0.0.20
client 127.0.0.1, connection from 127.0.0.1
client 127.0.0.20, connection from 127.0.0.20
client 2001:db8::7, connection from 127.0.0.20
```
<!-- capture: the four answers -->

- **From 127.0.0.20 with the header**: the CDN's word, believed.
- **From 127.0.0.1 with the same header**: someone on the internet who found your origin. Not in the range, so the header changes nothing.
- **From 127.0.0.20 without the header**: realip leaves the address alone when the header is missing.
- **An IPv6 visitor**: the header holds an IPv6 address and `$remote_addr` becomes one, although the connection is IPv4. Cloudflare has a setting, Pseudo IPv4, that can overwrite `CF-Connecting-IP` with a made-up IPv4 address and move the real one to `CF-Connecting-IPv6`, for origins whose software cannot store IPv6.

Everything after realip uses the visitor's address: the access log, `allow` and `deny`, `limit_req` keys, `geo`, and `$proxy_add_x_forwarded_for` toward your back ends. The next lesson shows the one place that must not.

## An address and a port: CloudFront-Viewer-Address

CloudFront sends `X-Forwarded-For` like everyone else, and on request also `CloudFront-Viewer-Address`, which the docs describe with the example `198.51.100.10:46532`: "the viewer's IP address is 198.51.100.10 and the request source port is 46532". It is added in an origin request policy, "but not in a cache policy". realip reads each entry with nginx's address-and-port parser, so a port in the header becomes `$remote_port`:

```sh runnable
sudo tee /etc/nginx/conf.d/cloudfront.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   CloudFront-Viewer-Address;

    default_type text/plain;
    location / {
        return 200 "client $remote_addr port $remote_port\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 http://static.example.test/ 2>/dev/null | grep -q '^client' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'CloudFront-Viewer-Address: 198.51.100.10:46532' http://static.example.test/
client 198.51.100.10 port 46532
```
<!-- capture: the address and port from the header -->

The port matters where several visitors share one address behind carrier-grade NAT: an abuse report that names an address and a time is ambiguous, one that adds the source port is not. Log `$remote_port` beside `$remote_addr` for that. The docs show an IPv4 example only; check what your logs show for an IPv6 viewer before relying on the port there.

## A chain whose last entry is the load balancer

Google Cloud's external Application Load Balancer, the global one built on Google Front Ends, connects to your back end from Google's published proxy ranges and "appends two IP addresses to the X-Forwarded-For header": the client's, then "The IP address of the load balancer's forwarding rule", the public address visitors connect to. With a header already present: `X-Forwarded-For: EXISTING_VALUE,CLIENT_IP,LOAD_BALANCER_IP`.

So the last entry is never the visitor. Here the front ends are 127.0.0.16/28 again, the forwarding rule's address is 198.51.100.5, and the visitor is 203.0.113.10:

```sh runnable
sudo tee /etc/nginx/conf.d/glb.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    set_real_ip_from 127.0.0.16/28;
    real_ip_header   X-Forwarded-For;

    default_type text/plain;
    location / {
        return 200 "client $remote_addr\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '^client' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 203.0.113.10,198.51.100.5' http://api.example.test/
client 198.51.100.5
```
<!-- capture: the load balancer's own address -->

Without `real_ip_recursive`, realip takes the last entry, and every visitor is the load balancer. Trust that address too and walk the list:

```sh runnable
sudo tee /etc/nginx/conf.d/glb.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name api.example.test;

    set_real_ip_from  127.0.0.16/28;
    set_real_ip_from  198.51.100.5;
    real_ip_header    X-Forwarded-For;
    real_ip_recursive on;

    default_type text/plain;
    location / {
        return 200 "client $remote_addr\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 203.0.113.10,198.51.100.5' http://api.example.test/ 2>/dev/null | grep -q '203.0.113.10' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 203.0.113.10,198.51.100.5' http://api.example.test/; curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 192.0.2.66,203.0.113.10,198.51.100.5' http://api.example.test/
client 203.0.113.10
client 203.0.113.10
```
<!-- capture: the visitor both times -->

- **`set_real_ip_from 198.51.100.5;`** marks the forwarding rule's address as trusted, so the walk steps over it.
- **`real_ip_recursive on;`** walks from the right and stops at the first address that is not trusted: 203.0.113.10.
- **The second request** carries a value the visitor typed, `192.0.2.66`, which the load balancer kept in front. The walk stops before it, so the forgery changes nothing. Google's own example says the same: only "the two addresses that the load balancer appends ... can be trusted".

Google also lets you rebuild the header on the load balancer with a custom request header, `x-forwarded-for:{client_ip_address},{server_ip_address}`, which drops what the visitor sent. The other providers fit the same pattern: AWS ALB in its default `append` mode puts the visitor last, so trusting the ALB's subnet without recursion is enough; Azure Application Gateway sends `IP:port` entries, which realip parses like CloudFront's; and a CDN in front of a load balancer is the two-hop chain of [[reverse-proxy-basics]], both ranges in `set_real_ip_from` and recursion on.

## Forwarded, the standard nobody reads

[RFC 7239](https://www.rfc-editor.org/rfc/rfc7239.html) (2014) defined one header for all of this: `Forwarded: for=203.0.113.7;proto=https;by=198.51.100.5`, with quoted IPv6 (`for="[2001:db8::7]:4711"`) and one element per proxy. The realip module cannot read it: it parses each comma-separated element as an address with an optional port, and `for=203.0.113.7;proto=https` is not one, so `real_ip_header Forwarded;` leaves `$remote_addr` unchanged. Few providers send it, and all of them also send `X-Forwarded-For` or their own header, so take that. If you must read it, a `map` with a regular expression can pull the first `for=` out for the log, but it cannot feed realip, which takes a header name and not a variable.

## Keeping the ranges current

Providers add ranges. A `set_real_ip_from` list that was right last year turns new visitors into CDN addresses, and an origin lock built from it (next lesson) refuses them. Every provider publishes its list for machines:

- Cloudflare: `https://www.cloudflare.com/ips-v4` and `ips-v6`, one CIDR per line.
- AWS: `https://ip-ranges.amazonaws.com/ip-ranges.json`, entries with `"service": "CLOUDFRONT"` (and for security groups, the managed prefix list `com.amazonaws.global.cloudfront.origin-facing`).
- Fastly: `https://api.fastly.com/public-ip-list`, JSON with `addresses` and `ipv6_addresses`.
- Azure Front Door: the `AzureFrontDoor.Backend` service tag, in Microsoft's downloadable service tag list.
- Google Cloud: the proxy ranges in its firewall rules documentation.

A script run daily by cron (a sketch, not run in this lab, since the lab has no internet) writes the include file and only reloads a configuration that passes `nginx -t`:

```sh
#!/bin/sh
# /usr/local/sbin/cdn-ranges: refresh Cloudflare's ranges for realip and geo
set -eu
tmp=$(mktemp)
{ curl -fsS -m 30 https://www.cloudflare.com/ips-v4; echo
  curl -fsS -m 30 https://www.cloudflare.com/ips-v6; echo
} | grep -E '^[0-9a-fA-F.:]+/[0-9]+$' > "$tmp"
[ "$(wc -l < "$tmp")" -ge 10 ] || { echo "list too short, keeping the old one" >&2; exit 1; }

sed 's/.*/set_real_ip_from &;/' "$tmp" > /etc/nginx/cdn-realip.conf.new
sed 's/.*/& 1;/'                "$tmp" > /etc/nginx/cdn-geo.conf.new
for f in cdn-realip.conf cdn-geo.conf; do
    [ -f /etc/nginx/$f ] && cp /etc/nginx/$f /etc/nginx/$f.old
    mv /etc/nginx/$f.new /etc/nginx/$f
done
if nginx -t -q; then
    nginx -s reload
else
    for f in cdn-realip.conf cdn-geo.conf; do mv /etc/nginx/$f.old /etc/nginx/$f; done
    echo "new ranges failed nginx -t, old ones restored" >&2; exit 1
fi
```

- **`curl -fsS -m 30`**: `-f` fails on an HTTP error instead of saving an error page as a range list; `-m 30` bounds it.
- **`grep -E '^...$'`** keeps only lines shaped like a CIDR, so a changed page cannot inject configuration.
- **The length check** refuses an empty or truncated download, which would otherwise trust nobody, or lock everyone out.
- **Two files from one list**: `cdn-realip.conf`, included in a `server` for realip, and `cdn-geo.conf`, included inside a `geo` block (`geo $realip_remote_addr $from_cdn { default 0; include /etc/nginx/cdn-geo.conf; }`), which the next lesson uses to lock the origin. The files live outside `conf.d`, so the `include conf.d/*.conf` line does not load them as `http`-level configuration.
- **`nginx -t` before the reload**, and the old files back if it fails.

```mistakes
- **`set_real_ip_from 0.0.0.0/0;` "to make it work".** Every visitor can then choose their address with one header. Trust only the provider's ranges.
- **Trusting `Fastly-Client-IP`, `True-Client-IP` or `X-Azure-ClientIP` without checking the provider's rules.** Fastly passes a visitor's own value unless your VCL overwrites it; Akamai does when "Allow Clients To Set True Client IP Header" is on; behind Front Door, `X-Azure-SocketIP` is the address the visitor cannot write.
- **Taking the last `X-Forwarded-For` entry behind Google Cloud's load balancer.** It is the load balancer's forwarding-rule address. Trust it and turn on `real_ip_recursive`.
- **`real_ip_header Forwarded;`.** realip cannot parse it and silently leaves the address alone.
- **A range list nobody updates.** New provider addresses become "visitors" or get locked out. Refresh it from the provider's machine-readable list, and test before reloading.
```

## Practice

```quiz
id: ca-fastly
question: "An origin behind Fastly trusts `Fastly-Client-IP` from Fastly's ranges. What can still go wrong with the default VCL?"
options:
  - "Nothing; Fastly always overwrites the header"
  - text: "A visitor who sends Fastly-Client-IP themselves has it passed through, so they choose their address"
    correct: true
  - "Fastly sends the header only to IPv6 origins"
  - "The header holds the shield POP's address"
explain: "Fastly: 'if a client sets this header themselves, we will use it'. Set it to client.ip in vcl_recv."
```

```quiz
id: ca-untrusted
question: "With `set_real_ip_from 127.0.0.16/28; real_ip_header CF-Connecting-IP;`, a request from 127.0.0.1 carries `CF-Connecting-IP: 203.0.113.7`. What is `$remote_addr`?"
options:
  - "203.0.113.7"
  - text: "127.0.0.1"
    correct: true
  - "127.0.0.16"
  - "Empty"
explain: "The connection is not from a trusted address, so the header is ignored."
```

```quiz
id: ca-port
question: "What does realip do with `CloudFront-Viewer-Address: 198.51.100.10:46532` when that is the real_ip_header?"
options:
  - "Rejects the request because of the port"
  - "Sets $remote_addr to the whole string"
  - text: "Sets $remote_addr to 198.51.100.10 and $remote_port to 46532"
    correct: true
  - "Ignores the header because it is not X-Forwarded-For"
explain: "realip parses each entry as an address with an optional port."
```

```quiz
id: ca-google
question: "Google Cloud's load balancer sends `X-Forwarded-For: 203.0.113.10,198.51.100.5`. Which entry is the load balancer's forwarding rule?"
options:
  - "203.0.113.10"
  - text: "198.51.100.5, the last one"
    correct: true
  - "Neither; Google sends the visitor only"
  - "Both"
explain: "It appends CLIENT_IP,LOAD_BALANCER_IP, so trust the last entry and turn on real_ip_recursive."
```

```quiz
id: ca-forwarded
question: "Why does `real_ip_header Forwarded;` leave the address unchanged?"
options:
  - "Because nginx forbids that header name"
  - text: "Because realip reads each element as an address with an optional port, and `for=...;proto=...` is not one"
    correct: true
  - "Because Forwarded is only sent over HTTP/2"
  - "Because real_ip_recursive is off"
explain: "Use X-Forwarded-For or the provider's own header."
```

```quiz
id: ca-script
question: "Why does the range refresh script check the list's length and run `nginx -t` before reloading?"
options:
  - text: "An empty or broken download would trust nobody or lock everyone out, and a file that fails the test must not reach a reload"
    correct: true
  - "Because nginx cannot read files longer than ten lines"
  - "Because Cloudflare rate-limits the list"
  - "Because reload deletes the old file"
explain: "Refuse a suspicious list, and restore the old files when the test fails."
```

```task
id: ca-cf
title: Trust CF-Connecting-IP from the CDN only
goal: |
  The setup writes `/etc/nginx/conf.d/cf.conf`, a server for `shop.example.test` on port 80 that answers `client $remote_addr`. Add realip to it so that the visitor's address comes from `CF-Connecting-IP`, believed only on connections from the CDN's range 127.0.0.16/28. A request from anywhere else keeps its own address, whatever headers it sends. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/cf.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      default_type text/plain;
      location / {
          return 200 "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Two directives at server level: `set_real_ip_from` with the range and `real_ip_header` with the header name."
  - "`curl --interface 127.0.0.21` sends from inside the range; plain curl sends from 127.0.0.1."
checks:
  - name: the CDN's header is believed
    run: |
      curl -sS -m 10 --interface 127.0.0.21 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/ 2>&1
    expect: "client 203.0.113.7"
    within: 30
  - name: the CDN's X-Forwarded-For is not the source
    run: |
      curl -sS -m 10 --interface 127.0.0.21 -H 'CF-Connecting-IP: 203.0.113.7' -H 'X-Forwarded-For: 192.0.2.99' http://shop.example.test/ 2>&1
    expect: "client 203.0.113.7"
  - name: the header from 127.0.0.1 is ignored
    run: |
      curl -sS -m 10 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/ 2>&1
    expect: "client 127.0.0.1"
  - name: the header from 127.0.0.66 is ignored
    run: |
      curl -sS -m 10 --interface 127.0.0.66 -H 'CF-Connecting-IP: 203.0.113.7' http://shop.example.test/ 2>&1
    expect: "client 127.0.0.66"
solution: |
  sudo tee /etc/nginx/conf.d/cf.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      set_real_ip_from 127.0.0.16/28;
      real_ip_header   CF-Connecting-IP;

      default_type text/plain;
      location / {
          return 200 "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ca-google-chain
title: Find the visitor behind Google's load balancer
goal: |
  The setup writes `/etc/nginx/conf.d/glb.conf`, a server for `api.example.test` on port 80 that answers `client $remote_addr`, with realip trusting the load balancer's front ends (127.0.0.16/28) for `X-Forwarded-For`. The load balancer's forwarding rule is 198.51.100.5, and it appends `CLIENT_IP,198.51.100.5` to the header. Every request now shows `client 198.51.100.5`. Make nginx report the visitor, ignore anything a visitor put in front, and still ignore the header from outside the front ends' range. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/glb.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      set_real_ip_from 127.0.0.16/28;
      real_ip_header   X-Forwarded-For;

      default_type text/plain;
      location / {
          return 200 "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "The last entry is the load balancer's own address: trust it with another `set_real_ip_from`."
  - "`real_ip_recursive on;` walks from the right past trusted entries."
checks:
  - name: the visitor from the load balancer's header
    run: |
      curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 203.0.113.10,198.51.100.5' http://api.example.test/ 2>&1
    expect: "client 203.0.113.10"
    within: 30
  - name: a value the visitor put in front changes nothing
    run: |
      curl -sS -m 10 --interface 127.0.0.20 -H 'X-Forwarded-For: 192.0.2.66,203.0.113.10,198.51.100.5' http://api.example.test/ 2>&1
    expect: "client 203.0.113.10"
  - name: the header from outside the range is ignored
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.10,198.51.100.5' http://api.example.test/ 2>&1
    expect: "client 127.0.0.1"
solution: |
  sudo tee /etc/nginx/conf.d/glb.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      set_real_ip_from  127.0.0.16/28;
      set_real_ip_from  198.51.100.5;
      real_ip_header    X-Forwarded-For;
      real_ip_recursive on;

      default_type text/plain;
      location / {
          return 200 "client $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
