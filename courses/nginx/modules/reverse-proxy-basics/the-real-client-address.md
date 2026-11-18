---
id: the-real-client-address
title: "The real client address: realip"
summary: "Behind a load balancer or a CDN, every connection to nginx comes from the proxy, and $remote_addr names the proxy. The realip module replaces it with the address the proxy put in a header, but only for connections from addresses you trust, so a client cannot choose its own address. Trust one proxy with set_real_ip_from and real_ip_header, see an untrusted client's header ignored, walk a chain of proxies with real_ip_recursive, keep the proxy's address in $realip_remote_addr, and see the access log and allow rules follow the new address."
minutes: 35
objectives:
  - "Say why `$remote_addr` names the proxy, and what the realip module changes"
  - "Trust a proxy with `set_real_ip_from` and read its header with `real_ip_header`, and know the default is `X-Real-IP`"
  - "See an untrusted client's header ignored, and a port in the header taken too"
  - "Walk a chain of proxies with `real_ip_recursive`, and see what trusting everything does"
  - "Read `$realip_remote_addr` and `$realip_remote_port`, and see logs and `allow` follow the new address"
  - "Send the right addresses on to the back end after realip"
sources:
  - title: "nginx: Module ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "nginx: set_real_ip_from"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html#set_real_ip_from
  - title: "nginx: real_ip_header"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html#real_ip_header
  - title: "nginx: real_ip_recursive"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html#real_ip_recursive
  - title: "nginx: CHANGES (realip ports 1.11.0, $realip_remote_addr 1.9.7, IPv6 in brackets 1.27.3)"
    url: https://nginx.org/en/CHANGES
  - title: "Apache httpd: mod_remoteip"
    url: https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html
  - title: "AWS: HTTP headers and Application Load Balancers (X-Forwarded-For)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/x-forwarded-headers.html
  - title: "Cloudflare: HTTP headers (CF-Connecting-IP)"
    url: https://developers.cloudflare.com/fundamentals/reference/http-headers/
---

## The address behind a proxy

In production nginx is often not the first thing a client reaches. A cloud load balancer, a CDN or another nginx sits in front, and every connection nginx accepts comes from it. `$remote_addr`, "client address", is then the proxy's, and so is everything built on it: the first field of the access log, `allow` and `deny`, `limit_req` keys, `geo` lookups. The real client is in a header the proxy added: `X-Forwarded-For`, appended to at each hop, as the last lesson showed; `X-Real-IP`; or a provider's own, such as Cloudflare's `CF-Connecting-IP`, which "provides the client IP address connecting to Cloudflare to the origin web server".

The [realip module](https://nginx.org/en/docs/http/ngx_http_realip_module.html) "is used to change the client address and optional port to those sent in the specified header field". "This module is not built by default, it should be enabled with the `--with-http_realip_module` configuration parameter." nginx.org's packages have it:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep realip
--with-http_realip_module
--with-stream_realip_module
```
<!-- capture: both realip modules among the configure arguments -->

`nginx -V` prints the configure arguments on standard error, `tr` puts one per line, and `grep` keeps the two realip ones. The stream one reads the address from the PROXY protocol for TCP and UDP ([[stream-tcp-and-udp]]); this lesson is the HTTP one.

| Syntax | Default | Context |
| --- | --- | --- |
| `set_real_ip_from address \| CIDR \| unix:;` | none | `http`, `server`, `location` |
| `real_ip_header field \| X-Real-IP \| X-Forwarded-For \| proxy_protocol;` | `real_ip_header X-Real-IP;` | `http`, `server`, `location` |
| `real_ip_recursive on \| off;` | `real_ip_recursive off;` | `http`, `server`, `location` |

- [`set_real_ip_from`](https://nginx.org/en/docs/http/ngx_http_realip_module.html#set_real_ip_from) "Defines trusted addresses that are known to send correct replacement addresses." One address or network per line, as many lines as needed. `unix:` trusts every UNIX-domain socket, and a host name (1.13.1) is resolved when the configuration is read. Nothing is trusted until one is set, and then the module does nothing for connections from anyone else.
- [`real_ip_header`](https://nginx.org/en/docs/http/ngx_http_realip_module.html#real_ip_header) "Defines the request header field whose value will be used to replace the client address." The default is `X-Real-IP`: with only `set_real_ip_from`, `X-Forwarded-For` is ignored.
- [`real_ip_recursive`](https://nginx.org/en/docs/http/ngx_http_realip_module.html#real_ip_recursive) chooses which address of a list to take, the last section.

## One trusted proxy

In the lab every connection comes from 127.0.0.1, so 127.0.0.1 plays the load balancer. Another client is easy to make: on Linux all of 127.0.0.0/8 is the machine itself, and `curl --interface 127.0.0.2` makes the connection come from 127.0.0.2, a client nginx does not trust.

```sh runnable
sudo tee /etc/nginx/conf.d/whoami.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    default_type text/plain;

    set_real_ip_from 127.0.0.1;
    real_ip_header   X-Forwarded-For;

    location / {
        return 200 "remote_addr=$remote_addr realip_remote_addr=$realip_remote_addr\n";
    }
    location = /port {
        return 200 "$remote_addr port $remote_port\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '^remote_addr' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/; curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/; curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/; curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.66, 192.0.2.20' http://example.test/; curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7:4711' http://example.test/port
remote_addr=127.0.0.1 realip_remote_addr=127.0.0.1
remote_addr=203.0.113.7 realip_remote_addr=127.0.0.1
remote_addr=127.0.0.2 realip_remote_addr=127.0.0.2
remote_addr=192.0.2.20 realip_remote_addr=127.0.0.1
203.0.113.7 port 4711
```
<!-- capture: the five answers -->

1. **No header** from the trusted proxy: nothing to replace the address with, so it stays 127.0.0.1.
2. **`X-Forwarded-For: 203.0.113.7`** from 127.0.0.1: trusted, so `$remote_addr` is now 203.0.113.7. [`$realip_remote_addr`](https://nginx.org/en/docs/http/ngx_http_realip_module.html#variables) "keeps the original client address" (1.9.7): the proxy's, 127.0.0.1.
3. **The same header from 127.0.0.2**, which is not in `set_real_ip_from`: the header is ignored, as it must be, since any client can send one. Both variables are the connection's own address.
4. **`203.0.113.66, 192.0.2.20`**: two addresses, and with `real_ip_recursive off` nginx takes "the last address sent in the request header field": 192.0.2.20. If that is a second proxy, this is the wrong answer; the last section fixes it.
5. **`203.0.113.7:4711`**: "The request header field value that contains an optional port is also used to replace the client port (1.11.0)." `$remote_port` became 4711, and `$realip_remote_port` keeps the original one. An AWS Application Load Balancer can add the port this way, with `routing.http.xff_client_port.enabled`; IPv6 addresses then come in brackets, `[2001:db8::7]:4711`, "according to RFC 3986", and since 1.27.3 an IPv6 address in brackets may also come without a port, `[2001:db8::7]`.

The replacement happens early: configured in `http` or `server`, as soon as the request's headers have been read; in a location, just before the access checks. Either way, everything that looks at the client afterwards sees the new address.

## Logs and access rules follow

```console runnable
$ sudo sed -i 's|^    location = /port {|    location /office/ {\n        allow 203.0.113.0/24;\n        deny  all;\n        try_files /nothing-here @office;\n    }\n    location @office {\n        return 200 "welcome $remote_addr\\n";\n    }\n&|' /etc/nginx/conf.d/whoami.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/office/ 2>/dev/null | grep -qx 403 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/office/; tail -n 1 /var/log/nginx/access.log; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/office/; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/office/
welcome 203.0.113.7
203.0.113.7 - - [16/Nov/2026:10:20:41 +0000] "GET /office/ HTTP/1.1" 200 20 "-" "curl/8.18.0" "203.0.113.7"
403
403
```
<!-- capture: welcome for the forwarded client, its address first in the access log, 403 for the proxy itself and for the untrusted 127.0.0.2 -->

The `sed` adds an `/office/` location, open to 203.0.113.0/24 only ([[access-control-and-auth]] teaches `allow` and `deny`); `\\n` in the sed command becomes `\n` in the file, the newline of the `return` text. The answer comes from a named location that `try_files` passes to: `return` runs before the access checks, so a `return` in `/office/` itself would answer everyone, `allow` and `deny` never consulted ([[access-control-and-auth]] shows the trap).

- **`welcome 203.0.113.7`**: `allow` checked the replaced address.
- **The access log line** starts with `$remote_addr`, now the client's. The stock `main` format ends with `"$http_x_forwarded_for"`, which shows the header as it came.
- **403 with no header**: the proxy's own address, 127.0.0.1, is not allowed.
- **403 from 127.0.0.2**: its forged `X-Forwarded-For` was ignored, so it is 127.0.0.2, and denied.

That last line is the whole security argument. `set_real_ip_from` must list only addresses you control or a provider publishes, because a trusted address can claim to be anyone, and every rule after it believes the claim. Logging `$realip_remote_addr` beside `$remote_addr` ([[logging]]) keeps the hop too, so a log line says who claimed what.

## A chain of proxies: real_ip_recursive

A request often passes several proxies. Say a client at 203.0.113.7 goes through a CDN edge at 192.0.2.20 and then your load balancer, 127.0.0.1 here, before nginx. Each appends the address it saw: the edge writes `203.0.113.7`, the load balancer appends `192.0.2.20`. A client can also start the list itself, with a forged `203.0.113.66`. The header that reaches nginx:

```
X-Forwarded-For: 203.0.113.66, 203.0.113.7, 192.0.2.20
```

Read from the right, each entry was written by the hop before it: `192.0.2.20` by your load balancer, `203.0.113.7` by the edge, and `203.0.113.66` by nobody you know. The client is the first address, from the right, that was not written about one of your own proxies. Three servers, three answers:

```sh runnable
sudo tee /etc/nginx/conf.d/whoami.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    default_type text/plain;
    set_real_ip_from  127.0.0.1;
    set_real_ip_from  192.0.2.0/24;
    real_ip_header    X-Forwarded-For;
    return 200 "recursive off:      $remote_addr\n";
}
server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;
    set_real_ip_from  127.0.0.1;
    set_real_ip_from  192.0.2.0/24;
    real_ip_header    X-Forwarded-For;
    real_ip_recursive on;
    return 200 "recursive on:       $remote_addr\n";
}
server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;
    set_real_ip_from  0.0.0.0/0;
    real_ip_header    X-Forwarded-For;
    real_ip_recursive on;
    return 200 "everything trusted: $remote_addr\n";
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '^everything' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for h in example.test www.example.test api.example.test; do curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.66, 203.0.113.7, 192.0.2.20' "http://$h/"; done
recursive off:      192.0.2.20
recursive on:       203.0.113.7
everything trusted: 203.0.113.66
```
<!-- capture: 192.0.2.20, 203.0.113.7 and the forged 203.0.113.66 -->

The docs: "If recursive search is disabled, the original client address that matches one of the trusted addresses is replaced by the last address sent in the request header field ... If recursive search is enabled, the original client address that matches one of the trusted addresses is replaced by the last non-trusted address sent in the request header field."

- **`recursive off`** took the last entry, `192.0.2.20`: the CDN edge, not the client. Right only when exactly one proxy sits in front.
- **`recursive on`** walked left: `192.0.2.20` is trusted, so on to `203.0.113.7`, which is not, and stopped there. The forged entry further left was never read.
- **Everything trusted** walked to the end of the list and took the first entry: the forgery. `set_real_ip_from 0.0.0.0/0` means any client can name its own address. It is the most common realip mistake.

The walk stops at the first untrusted address, so a list with an unknown proxy in the middle gives that proxy's address, never something left of it. The `geo` module's `proxy` and `proxy_recursive` ([[variables-and-maps]]) follow the same rule, for one variable only; realip changes the address for everything.

For a provider, trust its published ranges and use its header. Cloudflare recommends "that your logs or applications look at CF-Connecting-IP or True-Client-IP instead of X-Forwarded-For", since those have "a consistent format containing only one IP address": `real_ip_header CF-Connecting-IP;` and one `set_real_ip_from` per published network. An AWS Application Load Balancer appends to `X-Forwarded-For` by default ("The default value for this attribute is append"), so behind it nginx uses `X-Forwarded-For`, trusts the load balancer's subnet, and turns `real_ip_recursive on` if anything else sits in between. `real_ip_header proxy_protocol;` takes the address from the PROXY protocol instead, for a load balancer that speaks it ([[stream-tcp-and-udp]]).

Apache httpd's [mod_remoteip](https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html) does the same job with `RemoteIPHeader` and `RemoteIPTrustedProxy`, walking "in Right-to-Left order", with one difference: it rewrites the header to the entries it did not trust, where nginx leaves the header as it came.

## Passing it on

After realip, `$remote_addr` is the client, so `proxy_set_header X-Real-IP $remote_addr;` sends the application the client's true address. `X-Forwarded-For` needs a thought:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ sudo sed -i 's|^    return 200 "recursive on:       $remote_addr\\n";|    proxy_set_header X-Real-IP $remote_addr;\n    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;\n    location / { proxy_pass http://127.0.0.1:8081; }|' /etc/nginx/conf.d/whoami.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7, 192.0.2.20' http://www.example.test/ | jq -r '.headers["X-Real-IP"], .headers["X-Forwarded-For"]'
203.0.113.7
203.0.113.7, 192.0.2.20, 203.0.113.7
```
<!-- capture: X-Real-IP is the client; X-Forwarded-For ends with the client again, not with 127.0.0.1 -->

The `sed` replaces `www.example.test`'s `return` with two headers and a location that proxies to app1.

- **`X-Real-IP: 203.0.113.7`**: the client, one clean address.
- **`X-Forwarded-For`** ends with the client a second time. `$proxy_add_x_forwarded_for` appends `$remote_addr`, and realip has changed it, so the address of the hop nginx actually talked to, the load balancer, is not in the list. An application that walks this list from the right, as it should, still lands on the client, but the list no longer records the path. To append the true hop instead, write `proxy_set_header X-Forwarded-For "$http_x_forwarded_for, $realip_remote_addr";` (which leaves a leading `, ` when the client sent no header), or let the application read `X-Real-IP` and nothing else.

```console runnable
$ sudo rm /etc/nginx/conf.d/whoami.conf; sudo nginx -s reload
```

```mistakes
- **`set_real_ip_from 0.0.0.0/0`.** Every client names its own address, past every `allow`.
- **`set_real_ip_from` without `real_ip_header`.** The default is `X-Real-IP`; an `X-Forwarded-For` is ignored.
- **`real_ip_recursive off` behind two proxies.** You get the first proxy's address.
- **Trusting a CDN's ranges but reading `X-Forwarded-For`.** Use its single-address header, such as `CF-Connecting-IP`.
- **Losing the proxy's address.** Log `$realip_remote_addr` too.
- **Expecting realip to clean the header.** `X-Forwarded-For` reaches the back end as it came, plus whatever you append.
```

## Practice

```quiz
id: rr-default-header
question: "A server has `set_real_ip_from 10.0.0.0/8;` and nothing else from the realip module. A request from 10.0.0.5 carries `X-Forwarded-For: 203.0.113.7`. What is `$remote_addr`?"
options:
  - "203.0.113.7"
  - text: "10.0.0.5: the default real_ip_header is X-Real-IP, so X-Forwarded-For is not read"
    correct: true
  - "Empty"
  - "nginx -t fails without real_ip_header"
explain: "Add `real_ip_header X-Forwarded-For;`."
```

```quiz
id: rr-untrusted
question: "With `set_real_ip_from 127.0.0.1;` and `real_ip_header X-Forwarded-For;`, a client at 198.51.100.4 sends `X-Forwarded-For: 203.0.113.7`. What is `$remote_addr`?"
options:
  - "203.0.113.7"
  - text: "198.51.100.4"
    correct: true
  - "127.0.0.1"
  - "198.51.100.4, 203.0.113.7"
explain: "Only connections from trusted addresses have their header used."
```

```quiz
id: rr-recursive
question: "Trusted: 127.0.0.1 and 192.0.2.0/24, header X-Forwarded-For, `real_ip_recursive on`. From 127.0.0.1 comes `X-Forwarded-For: 198.51.100.1, 203.0.113.7, 192.0.2.20`. What is `$remote_addr`?"
options:
  - "192.0.2.20"
  - text: "203.0.113.7"
    correct: true
  - "198.51.100.1"
  - "127.0.0.1"
explain: "From the right: 192.0.2.20 is trusted, 203.0.113.7 is not, so the walk stops there."
```

```quiz
id: rr-norecursive
question: "The same request and trust, but `real_ip_recursive off`. What is `$remote_addr`?"
options:
  - text: "192.0.2.20, the last address in the header"
    correct: true
  - "203.0.113.7"
  - "198.51.100.1"
  - "127.0.0.1"
explain: "Without recursion nginx takes the last address, trusted or not."
```

```quiz
id: rr-everything
question: "Why is `set_real_ip_from 0.0.0.0/0;` with `real_ip_recursive on` dangerous?"
options:
  - "It disables IPv6"
  - text: "Every entry is trusted, so nginx takes the leftmost one, which the client wrote"
    correct: true
  - "It makes nginx resolve every address"
  - "It slows every request"
explain: "With nothing untrusted to stop at, the walk reaches the start of the list."
```

```quiz
id: rr-var
question: "After realip has replaced the address, where is the proxy's own address?"
options:
  - "`$remote_addr`"
  - text: "`$realip_remote_addr`"
    correct: true
  - "`$proxy_host`"
  - "It is lost"
explain: "And `$realip_remote_port` keeps the original port."
```

```task
id: rr-trust
title: Trust the load balancer
goal: |
  The setup writes `/etc/nginx/conf.d/whoami.conf`: `example.test` answers `/whoami` with `$remote_addr`. In this lab, 127.0.0.1 is your load balancer, and it puts the client's address in `X-Forwarded-For`. Change the server so that `$remote_addr` is the client's address for requests from 127.0.0.1 only: a request from 127.0.0.2 (`curl --interface 127.0.0.2`) with the same header must keep its own address. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/whoami.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      default_type text/plain;

      location = /whoami {
          return 200 "$remote_addr\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "`set_real_ip_from` names the trusted address."
  - "The default `real_ip_header` is `X-Real-IP`; this proxy uses `X-Forwarded-For`."
checks:
  - name: the load balancer's header is used
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/whoami 2>&1
    expect: 203.0.113.7
    within: 30
  - name: an untrusted client's header is ignored
    run: |
      curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 203.0.113.7' http://example.test/whoami 2>&1
    expect: 127.0.0.2
  - name: no header leaves the load balancer's own address
    run: curl -sS -m 10 http://example.test/whoami 2>&1
    expect: 127.0.0.1
solution: |
  sudo tee /etc/nginx/conf.d/whoami.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name example.test;
      default_type text/plain;
      set_real_ip_from 127.0.0.1;
      real_ip_header   X-Forwarded-For;

      location = /whoami {
          return 200 "$remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rr-chain
title: Behind a CDN and a load balancer
goal: |
  The setup writes `/etc/nginx/conf.d/office.conf`: `www.example.test` answers `/` with `$remote_addr`, and its `/office/` is open to 203.0.113.0/24 only. Requests come from your load balancer, 127.0.0.1, which appends to `X-Forwarded-For`, and before it from your CDN's edges in 192.0.2.0/24, which do the same. Make `$remote_addr` the real client: for `X-Forwarded-For: 203.0.113.66, 203.0.113.7, 192.0.2.20` it must be 203.0.113.7, who may then open `/office/`, while a header sent by anyone else is ignored and an unknown proxy in the list stops the walk. Reload.
setup: |
  sudo tee /etc/nginx/conf.d/office.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      default_type text/plain;

      location / {
          return 200 "$remote_addr\n";
      }
      location /office/ {
          allow 203.0.113.0/24;
          deny  all;
          try_files /nothing-here @office;
      }
      location @office {
          return 200 "welcome $remote_addr\n";
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Two `set_real_ip_from` lines, one for each kind of proxy."
  - "`real_ip_recursive on` walks past the trusted entries from the right."
checks:
  - name: the client behind both proxies is found
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.66, 203.0.113.7, 192.0.2.20' http://www.example.test/ 2>&1
    expect: 203.0.113.7
    within: 30
  - name: that client may open /office/
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.66, 203.0.113.7, 192.0.2.20' http://www.example.test/office/ 2>&1
    expect: welcome 203.0.113.7
  - name: an unknown proxy in the list stops the walk
    run: |
      curl -sS -m 10 -H 'X-Forwarded-For: 203.0.113.7, 198.51.100.9, 192.0.2.20' http://www.example.test/ 2>&1
    expect: 198.51.100.9
  - name: an untrusted client cannot claim the office network
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' --interface 127.0.0.2 -H 'X-Forwarded-For: 203.0.113.7' http://www.example.test/office/ 2>&1
    expect: "403"
solution: |
  sudo tee /etc/nginx/conf.d/office.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      default_type text/plain;
      set_real_ip_from  127.0.0.1;
      set_real_ip_from  192.0.2.0/24;
      real_ip_header    X-Forwarded-For;
      real_ip_recursive on;

      location / {
          return 200 "$remote_addr\n";
      }
      location /office/ {
          allow 203.0.113.0/24;
          deny  all;
          try_files /nothing-here @office;
      }
      location @office {
          return 200 "welcome $remote_addr\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
